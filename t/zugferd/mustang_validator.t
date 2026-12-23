use Test::More;
use Test::Exception;
use Data::Dumper;

use strict;
use warnings;
use utf8;

use lib 't';

use File::Temp qw(tempfile);
use Support::TestSetup;

Support::TestSetup::login();

my $good_xml = 't/xml_invoice/corpus/EN16931_1_Teilrechnung.cii.xml';
my $good_pdf = 't/xml_invoice/corpus/zugferd_2p1_BASIC_Einfach.pdf';

use_ok "SL::ZUGFeRD::MustangValidator";

# Tests that do not need a configured validator

{
  my $res = SL::ZUGFeRD::MustangValidator->validate('t/zugferd/does-not-exist.xml');
  is $res->{result}, SL::ZUGFeRD::MustangValidator::RES_INPUT_ERROR(), 'missing file is an input error';
  is $res->{valid}, 0, 'missing file is not valid';
  ok !SL::ZUGFeRD::MustangValidator->is_valid('t/zugferd/does-not-exist.xml'), 'is_valid is fail-closed for a missing file';

  throws_ok { SL::ZUGFeRD::MustangValidator->validate() }
    qr/1 parameter was passed/, 'giving no file dies';
  throws_ok { SL::ZUGFeRD::MustangValidator->validate($good_xml, unknown_option => 1) }
    qr/4 parameters were passed/i, 'giving an unknown parameter dies';
}

{
  my $valid_report = q{<?xml version="1.0" encoding="UTF-8"?>
<validation filename="test.pdf" datetime="2026-12-22 17:56:17">
  <xml>
    <messages>
      <warning type="4" location="/some/path" criterion="false">[PEPPOL-EN16931-R008]-Document MUST not contain empty elements.</warning>
      <notice type="27" location="/some/other/path" criterion="ram:ID">[PEPPOL-EN16931-R001]-Business process MUST be provided.</notice>
    </messages>
    <summary status="valid"/>
  </xml>
  <messages></messages>
  <summary status="valid"/>
</validation>};

  my $parsed = SL::ZUGFeRD::MustangValidator::_parse_report($valid_report);
  ok $parsed, 'real-shaped report parses';
  is $parsed->{valid}, 1, 'valid summaries are parsed as valid';
  is scalar(@{ $parsed->{errors} }), 0, 'real-shaped report has no errors';
  is scalar(@{ $parsed->{warnings} }), 1, 'real-shaped report has one warning';
  is $parsed->{warnings}[0]{text}, '[PEPPOL-EN16931-R008]-Document MUST not contain empty elements.', 'warning text is kept';
  is $parsed->{warnings}[0]{location}, '/some/path', 'warning location is kept';
  is scalar(@{ $parsed->{notices} }), 1, 'real-shaped report has one notice';
  is $parsed->{notices}[0]{type}, '27', 'notice attributes are kept';

  my $invalid_report = $valid_report;
  $invalid_report =~ s/status="valid"/status="invalid"/g;
  $parsed = SL::ZUGFeRD::MustangValidator::_parse_report($invalid_report);
  ok $parsed, 'invalid report parses';
  is $parsed->{valid}, 0, 'invalid summaries are parsed as invalid';

  ok !defined SL::ZUGFeRD::MustangValidator::_parse_report('not xml at all'), 'non-XML stdout does not parse';
}

my $java = $::lx_office_conf{applications}{java};
my $jar  = $::lx_office_conf{applications}{mustang_jar};

if (!$java || !$jar || !-f $jar) {
  done_testing;
  diag 'Skipping Mustang validation tests: java/mustang_jar not configured.';
  exit;
}

{
  my $res = SL::ZUGFeRD::MustangValidator->validate($good_xml);
#   diag Dumper($res);
  is $res->{result}, SL::ZUGFeRD::MustangValidator::RES_OK(), 'valid XML file validates';
  is $res->{valid}, 1, 'valid XML file is valid';
  ok !!SL::ZUGFeRD::MustangValidator->is_valid($good_xml), 'is_valid accepts a valid XML file';

  $res = SL::ZUGFeRD::MustangValidator->validate($good_pdf);
  is $res->{result}, SL::ZUGFeRD::MustangValidator::RES_OK(), 'valid PDF file validates';
  is $res->{valid}, 1, 'valid PDF file is valid';
  ok !!SL::ZUGFeRD::MustangValidator->is_valid($good_pdf), 'is_valid accepts a valid PDF file';
}

{
  my $res = SL::ZUGFeRD::MustangValidator->validate('t/xml_invoice/corpus/EN16931_2_Teilrechnung.pdf');
#   diag Dumper($res);
  is $res->{result}, SL::ZUGFeRD::MustangValidator::RES_OK(), 'corpus PDF with warnings and notices validates';
  is $res->{valid}, 1, 'corpus PDF with warnings and notices is valid';
  is scalar(@{ $res->{errors} }), 0, 'corpus PDF has no errors';
  is scalar(@{ $res->{warnings} }), 1, 'corpus PDF has one warning';
  is scalar(@{ $res->{notices} }), 8, 'corpus PDF has eight notices';
}

{
  my (undef, $broken_file) = tempfile('mustang-broken-XXXXXX', SUFFIX => '.xml', TMPDIR => 1);
  open my $fh, '>:raw', $broken_file or die "Could not create $broken_file: $!";
  print {$fh} '<xml><broken';
  close $fh;

  my $res = SL::ZUGFeRD::MustangValidator->validate($broken_file);
#   diag Dumper($res);
  ok !$res->{valid}, 'broken XML file is not valid';
  isnt $res->{result}, SL::ZUGFeRD::MustangValidator::RES_OK(), 'broken XML file is not RES_OK';
  ok !SL::ZUGFeRD::MustangValidator->is_valid($broken_file), 'is_valid rejects a broken XML file';
}

{
  my $res = SL::ZUGFeRD::MustangValidator->validate_with_pdf_report($good_xml);
#   diag Dumper($res);
  is $res->{valid}, 1, 'PDF report run validates';
  isa_ok $res->{pdf_report}, 'SL::SessionFile', 'PDF report run returns a session file object';
  if ($res->{pdf_report}) {
    like $res->{pdf_report}->file_name, qr/_result\.pdf$/, 'session file has a _result.pdf name';
    ok $res->{pdf_report}->exists, 'session file exists on disk';
    ok $res->{pdf_report}->size > 0, 'session file is not empty';
  }
}

$::auth->destroy_session;

done_testing;
