# -*- Mode: perl; indent-tabs-mode: nil -*-
#
# Tests for the optional attachments/documents columns in the transaction
# reports ar.pl (ar_transactions) and ap.pl (ap_transactions).

use strict;
use Test::More;

use lib 't';
use utf8;

use CGI;
use File::Path qw(make_path);
use File::Temp;
use Template;

use Support::TestSetup;
use Support::Integration;

use SL::Form;
use SL::File;
use SL::Layout::Classic;
use SL::Request;

use SL::Dev::ALL qw(:ALL);
use SL::Dev::File qw(create_uploaded create_created);

Support::TestSetup::login();
Support::Integration::setup();

# set locale to en so we can match texts
local $::locale = Locale->new('en');

# the reports need a layout with an action bar
$::request = SL::Request->new(cgi => CGI->new({}), layout => SL::Layout::Classic->new);
$::request->presenter->{template} = Template->new(Support::TestSetup->template_config());

# run an old-style bin/mozilla script and capture stdout
sub run_mozilla {
  my ($script, $action, %vars) = @_;
  my $output = '';
  open(my $fh, '>', \$output) or die $!;
  my $old = select $fh;
  local $::form = Form->new('');
  $::form->{$_} = $vars{$_} for keys %vars;
  local $ENV{REQUEST_URI} = "http://localhost/$script.pl";
  my $ok = eval {
    require "bin/mozilla/$script.pl";
    no strict 'refs';
    &{ "main::$action" }();
    1;
  };
  my $err = $ok ? '' : ($@ // '');
  select $old;
  close $fh;
  return ($output, $err);
}

my $temp_dir = File::Temp::tempdir('kivi-t-report-documents.XXXXXX', TMPDIR => 1, CLEANUP => 1);

{
  # temporary document storage
  local $::lx_office_conf{paths}->{document_path} = "$temp_dir/storage";
  make_path("$temp_dir/storage");
  $::instance_conf->data;
  local $::instance_conf->{data}{doc_files}    = 1;
  local $::instance_conf->{data}{doc_storage}  = 1; # report columns are guarded by doc_storage

  note('create test records with files');
  my $customer = new_customer->save;
  my $invoice  = create_sales_invoice(customer => $customer, invnumber => 'RE-DOC-1');
  create_created(object_id => $invoice->id, object_type => 'invoice',
                 file_name => 'Rechnung_RE-DOC-1.pdf', file_contents => 'pdf-content');
  create_uploaded(object_id => $invoice->id, object_type => 'invoice',
                  file_name => 'note.txt', file_contents => 'attachment');

  my $vendor = new_vendor->save;
  my $pi     = create_minimal_purchase_invoice(vendor => $vendor, invnumber => 'PI-DOC-1');
  SL::File->save(object_id => $pi->id, object_type => 'purchase_invoice',
                 file_type => 'document', source => 'uploaded',
                 file_name => 'Lieferantenrechnung_PI-DOC-1.pdf', mime_type => 'application/pdf',
                 file_contents => 'supplier-pdf');

  note('ar_transactions with l_documents/l_attachments');
  my ($out, $err) = run_mozilla('ar', 'ar_transactions', l_documents => 'Y', l_attachments => 'Y');
  ok(!$err, 'ar_transactions renders without error' . ($err ? ": $err" : ''));
  like($out, qr/Dokumente|Documents/, 'documents column header present');
  like($out, qr/Rechnung_RE-DOC-1\.pdf/, 'ar report lists the invoice document');
  like($out, qr/File\/download/, 'ar document has a download link');
  like($out, qr/note\.txt/, 'ar report lists the attachment');

  note('ap_transactions with l_documents/l_attachments');
  my ($out2, $err2) = run_mozilla('ap', 'ap_transactions', l_documents => 'Y', l_attachments => 'Y');
  ok(!$err2, 'ap_transactions renders without error' . ($err2 ? ": $err2" : ''));
  like($out2, qr/Lieferantenrechnung_PI-DOC-1\.pdf/, 'ap report lists the uploaded supplier document');
  like($out2, qr/File\/download/, 'ap document has a download link');

  note('columns hidden without l_documents/l_attachments');
  my ($out3) = run_mozilla('ar', 'ar_transactions');
  unlike($out3, qr/File\/download/, 'ar report without l_documents: no file links');
  my ($out4) = run_mozilla('ap', 'ap_transactions');
  unlike($out4, qr/File\/download/, 'ap report without l_documents: no file links');

  note('cleanup');
  SL::File->delete_all(object_id => $invoice->id, object_type => 'invoice');
  SL::File->delete_all(object_id => $pi->id,     object_type => 'purchase_invoice');
  $pi->delete;
  $invoice->delete;
  $vendor->delete;
  $customer->delete;
  pass('cleanup done');
}

done_testing();
