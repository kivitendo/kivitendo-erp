# -*- Mode: perl; indent-tabs-mode: nil -*-
#
# Tests for SL::Controller::Invoice's PDF export actions
# (files_pdf_export / webdav_pdf_export) as called from the transaction
# reports ar.pl (module=ar) and ap.pl (module=ap).

use strict;
use Test::More;
use Test::Exception;

use lib 't';
use utf8;

use Archive::Zip;
use Cwd;
use File::Path qw(make_path);
use File::Slurp qw(read_file);
use File::Temp;

use Support::TestSetup;
use Support::Integration;

use SL::Form;
use SL::File;
use SL::Webdav;
use SL::Controller::Invoice;
use SL::DB::Helper::TypeDataProxy;

use SL::Dev::ALL qw(:ALL);
use SL::Dev::File qw(create_uploaded create_created);

Support::TestSetup::login();
Support::Integration::setup();

# set locale to en so we can match error messages
local $::locale = Locale->new('en');

ok($::auth->assert('ar_transactions', 1), 'test user has ar_transactions');
ok($::auth->assert('ap_transactions', 1), 'test user has ap_transactions');

my $temp_dir    = File::Temp::tempdir('kivi-t-invoice-pdf-export.XXXXXX', TMPDIR => 1, CLEANUP => 1);
my $storage_dir = "$temp_dir/storage";
my $repo_cwd    = Cwd::getcwd();

# run a controller action with a fresh form and capture stdout
sub run_action {
  my ($action, %vars) = @_;
  my $output = '';
  open(my $fh, '>', \$output) or die $!;
  my $old = select $fh;
  local $::form = Form->new('');
  $::form->{$_} = $vars{$_} for keys %vars;
  my $ok = eval { SL::Controller::Invoice->new->_run_action($action); 1 };
  my $err = $ok ? '' : ($@ // '');
  select $old;
  close $fh;
  return ($output, $err);
}

# extract the zip from the action output (after the HTTP headers)
sub zip_from_output {
  my ($out) = @_;
  my $pos = index($out // '', "PK\x03\x04");
  return undef if $pos < 0;
  my ($fh, $tmp) = File::Temp::tempfile('kivi-t-zip.XXXXXX', TMPDIR => 1, SUFFIX => '.zip');
  binmode $fh;
  print $fh substr($out, $pos);
  close $fh;
  my $zip = Archive::Zip->new;
  return undef unless $zip->read($tmp) == Archive::Zip::AZ_OK;
  return ($zip, $tmp);
}

sub zip_member_names {
  my ($zip) = @_;
  return [ sort map { $_->fileName } $zip->members ];
}

sub zip_member_content {
  my ($zip, $zipfile, $name) = @_;
  my $target = "$temp_dir/extracted_$$";
  unlink $target;
  $zip->extractMember($name, $target) == Archive::Zip::AZ_OK or return undef;
  my $content = read_file($target);
  unlink $target;
  return $content;
}

{
  # use a temporary document storage so the test doesn't touch real documents
  local $::lx_office_conf{paths}->{document_path} = $storage_dir;
  make_path($storage_dir);
  $::instance_conf->data;
  local $::instance_conf->{data}{doc_files} = 1;

  note('TypeData documents topic');
  my %expect = (
    'SL::DB::Invoice' => {
      ar_transaction                     => [qw(invoice invoice)],
      ar_transaction_storno              => [qw(invoice invoice)],
      invoice                            => [qw(invoice invoice)],
      invoice_storno                     => [qw(invoice invoice)],
      invoice_for_advance_payment        => [qw(invoice_for_advance_payment invoice_for_advance_payment)],
      invoice_for_advance_payment_storno => [qw(invoice_for_advance_payment invoice_for_advance_payment)],
      final_invoice                      => [qw(final_invoice final_invoice)],
      credit_note                        => [qw(credit_note credit_note)],
      credit_note_storno                 => [qw(credit_note credit_note)],
    },
    'SL::DB::PurchaseInvoice' => {
      ap_transaction              => [qw(purchase_invoice accounts_payable)],
      ap_transaction_storno       => [qw(purchase_invoice accounts_payable)],
      purchase_invoice            => [qw(purchase_invoice purchase_invoice)],
      purchase_invoice_storno     => [qw(purchase_invoice purchase_invoice)],
      purchase_credit_note        => [qw(purchase_credit_note purchase_invoice)],
      purchase_credit_note_storno => [qw(purchase_credit_note purchase_invoice)],
    },
  );
  my %expect_sources = (
    'SL::DB::Invoice'         => [qw(uploaded created)],
    'SL::DB::PurchaseInvoice' => [qw(uploaded created)],
  );
  for my $class (sort keys %expect) {
    for my $type (sort keys %{ $expect{$class} }) {
      my $td = SL::DB::Helper::TypeDataProxy->new($class, $type);
      is(join('/', $td->documents('file_object_type'), $td->documents('webdav_type')),
         join('/', @{ $expect{$class}{$type} }),
         "$class $type documents mapping");
      is_deeply($td->documents('file_sources'), $expect_sources{$class},
                "$class $type file_sources");
    }
  }

  note('create test records and documents');
  my $customer      = new_customer->save;
  my $vendor        = new_vendor->save;
  my $invoice       = create_sales_invoice(customer => $customer, invnumber => 'RE-EXPORT-1');
  my $invoice_nodoc = create_sales_invoice(customer => $customer, invnumber => 'RE-EXPORT-2');
  my $purchase_inv  = create_minimal_purchase_invoice(vendor => $vendor, invnumber => 'PI-EXPORT-1');

  # note: the filesystem backend only creates a new version if the file size
  # changes, so the contents must differ in length
  create_created(object_id => $invoice->id, object_type => 'invoice',
                 file_name => 'Rechnung_RE-EXPORT-1.pdf', file_contents => 'pdf-v1');
  create_created(object_id => $invoice->id, object_type => 'invoice',
                 file_name => 'Rechnung_RE-EXPORT-1.pdf', file_contents => 'pdf-v2-newer-version');
  create_uploaded(object_id => $invoice->id, object_type => 'invoice',
                  file_name => 'uploaded_attachment.txt', file_contents => 'uploaded');
  # uploaded document (e.g. ZUGFeRD XML) on the sales invoice, e.g. from data
  # imports: must be exported as well (VK exports uploaded + created)
  SL::File->save(object_id => $invoice->id, object_type => 'invoice',
                 file_type => 'document', source => 'uploaded',
                 file_name => 'zugferd.xml', mime_type => 'application/xml',
                 file_contents => '<xml/>');
  # the purchase invoice's document is the uploaded supplier invoice
  SL::File->save(object_id => $purchase_inv->id, object_type => 'purchase_invoice',
                 file_type => 'document', source => 'uploaded',
                 file_name => 'Lieferantenrechnung_PI-EXPORT-1.pdf', mime_type => 'application/pdf',
                 file_contents => 'ap-uploaded-pdf');
  create_created(object_id => $purchase_inv->id, object_type => 'purchase_invoice',
                 file_name => 'Rechnung_PI-EXPORT-1.pdf', file_contents => 'ap-pdf-v1');

  note('files_pdf_export, module=ar (sales)');
  {
    my ($out, $err) = run_action('files_pdf_export', id => [$invoice->id], module => 'ar');
    ok(!$err, 'no error' . ($err ? ": $err" : ''));
    my ($zip, $zipfile) = zip_from_output($out);
    ok($zip, 'output is a zip');
    if ($zip) {
      is_deeply(zip_member_names($zip), ['Rechnung_RE-EXPORT-1.pdf', 'zugferd.xml'],
                'zip contains the created document and the uploaded document (attachment excluded)');
      is(zip_member_content($zip, $zipfile, 'Rechnung_RE-EXPORT-1.pdf'), 'pdf-v2-newer-version',
         'zip contains the newest version (v2)');
      is(zip_member_content($zip, $zipfile, 'zugferd.xml'), '<xml/>', 'uploaded content ok');
    }
  }

  note('files_pdf_export, module=ap (purchase)');
  {
    my ($out, $err) = run_action('files_pdf_export', id => [$purchase_inv->id], module => 'ap');
    ok(!$err, 'no error' . ($err ? ": $err" : ''));
    my ($zip, $zipfile) = zip_from_output($out);
    ok($zip, 'output is a zip');
    if ($zip) {
      is_deeply(zip_member_names($zip), ['Lieferantenrechnung_PI-EXPORT-1.pdf', 'Rechnung_PI-EXPORT-1.pdf'],
                'zip contains the uploaded supplier document and the created document');
      is(zip_member_content($zip, $zipfile, 'Lieferantenrechnung_PI-EXPORT-1.pdf'), 'ap-uploaded-pdf', 'uploaded content ok');
      is(zip_member_content($zip, $zipfile, 'Rechnung_PI-EXPORT-1.pdf'), 'ap-pdf-v1', 'created content ok');
    }
  }

  note('files_pdf_export with record without documents fails with proper error (if nothing at all was found)');
  {
    my ($out, $err) = run_action('files_pdf_export', id => [$invoice_nodoc->id], module => 'ar');
    like($err, qr/No Dokument found/i, 'dies with "No Dokument found"');
  }

  note('files_pdf_export: record without document is listed in errors.txt inside the zip');
  {
    my ($out, $err) = run_action('files_pdf_export', id => [$invoice->id, $invoice_nodoc->id], module => 'ar');
    ok(!$err, 'no error' . ($err ? ": $err" : ''));
    my ($zip, $zipfile) = zip_from_output($out);
    ok($zip, 'output is a zip');
    if ($zip) {
      my @names = @{ zip_member_names($zip) };
      ok((grep { $_ eq 'errors.txt' } @names), 'zip contains errors.txt');
      ok((grep { $_ eq 'Rechnung_RE-EXPORT-1.pdf' } @names), 'zip still contains the existing document');
      my $errcontent = zip_member_content($zip, $zipfile, 'errors.txt');
      like($errcontent, qr/No Dokument found/is, 'errors.txt mentions the missing document');
      like($errcontent, qr/RE-EXPORT-2/, 'errors.txt names the record without document');
    }
  }

  note('invalid module is rejected');
  {
    my ($out, $err) = run_action('files_pdf_export', id => [$invoice->id], module => 'xx');
    like($err, qr/invalid module/i, 'dies with "invalid module"');
  }

  note('webdav_pdf_export, module=ar (sales)');
  chdir $temp_dir; # webdav paths are relative to the cwd
  {
    my $webdav = SL::Webdav->new(type => 'invoice', number => 'RE-EXPORT-1');
    my $wf = SL::Webdav::File->new(webdav => $webdav, filename => 'Rechnung_RE-EXPORT-1.pdf');
    $wf->store(data => \'webdav-v1');
    $wf->store(data => \'webdav-v2-latest');

    my ($out, $err) = run_action('webdav_pdf_export', id => [$invoice->id], module => 'ar');
    ok(!$err, 'no error' . ($err ? ": $err" : ''));
    my ($zip, $zipfile) = zip_from_output($out);
    ok($zip, 'output is a zip');
    if ($zip) {
      is_deeply(zip_member_names($zip), ['Rechnung_RE-EXPORT-1.pdf'], 'zip contains the webdav file');
      is(zip_member_content($zip, $zipfile, 'Rechnung_RE-EXPORT-1.pdf'), 'webdav-v2-latest',
         'zip contains the newest webdav version (v2)');
    }
  }

  note('webdav_pdf_export, module=ap (purchase_invoice -> einkaufsrechnungen)');
  {
    my $webdav = SL::Webdav->new(type => 'purchase_invoice', number => 'PI-EXPORT-1');
    my $wf = SL::Webdav::File->new(webdav => $webdav, filename => 'PI-EXPORT-1.pdf');
    $wf->store(data => \'ap-webdav');

    my ($out, $err) = run_action('webdav_pdf_export', id => [$purchase_inv->id], module => 'ap');
    ok(!$err, 'no error' . ($err ? ": $err" : ''));
    my ($zip, $zipfile) = zip_from_output($out);
    ok($zip, 'output is a zip');
    if ($zip) {
      is_deeply(zip_member_names($zip), ['PI-EXPORT-1.pdf'], 'zip contains the webdav file');
      is(zip_member_content($zip, $zipfile, 'PI-EXPORT-1.pdf'), 'ap-webdav', 'content ok');
    }
  }

  note('webdav_pdf_export with record without webdav documents fails with proper error (if nothing at all was found)');
  {
    my ($out, $err) = run_action('webdav_pdf_export', id => [$invoice_nodoc->id], module => 'ar');
    like($err, qr/No Dokument found/i, 'dies with "No Dokument found"');
  }

  note('webdav_pdf_export: record without webdav document is listed in errors.txt inside the zip');
  {
    my ($out, $err) = run_action('webdav_pdf_export', id => [$invoice->id, $invoice_nodoc->id], module => 'ar');
    ok(!$err, 'no error' . ($err ? ": $err" : ''));
    my ($zip, $zipfile) = zip_from_output($out);
    ok($zip, 'output is a zip');
    if ($zip) {
      my @names = @{ zip_member_names($zip) };
      ok((grep { $_ eq 'errors.txt' } @names), 'zip contains errors.txt');
      ok((grep { $_ eq 'Rechnung_RE-EXPORT-1.pdf' } @names), 'zip still contains the existing webdav document');
      my $errcontent = zip_member_content($zip, $zipfile, 'errors.txt');
      like($errcontent, qr/No Dokument found/is, 'errors.txt mentions the missing document');
      like($errcontent, qr/RE-EXPORT-2/, 'errors.txt names the record without document');
    }
  }
  chdir $repo_cwd;

  note('cleanup');
  SL::File->delete_all(object_id => $invoice->id,      object_type => 'invoice');
  SL::File->delete_all(object_id => $purchase_inv->id, object_type => 'purchase_invoice');
  $purchase_inv->delete;
  $invoice->delete;
  $invoice_nodoc->delete;
  $vendor->delete;
  $customer->delete;
  pass('cleanup done');
}

done_testing();
