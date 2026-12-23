package SL::ZUGFeRD::MustangValidator;

use strict;

use Cwd;
use File::Spec;
use File::Temp ();
use IPC::Run qw();
use Params::Validate qw(validate_pos SCALAR BOOLEAN);
use XML::LibXML;

use SL::Locale::String qw(t8);
use SL::SessionFile;
use SL::System::Process;

use constant RES_OK              => 0;
use constant RES_INVALID         => 1;
use constant RES_VALIDATOR_ERROR => 2;
use constant RES_NOT_CONFIGURED  => 3;
use constant RES_INPUT_ERROR     => 4;

sub is_valid {
  my ($class, $file) = validate_pos(@_,
    { type => SCALAR },
    { type => SCALAR },
  );

  return !!_validate($file)->{valid};
}

sub validate {
  my ($class, $file) = validate_pos(@_,
    { type => SCALAR },
    { type => SCALAR },
  );

  return _validate($file);
}

sub validate_with_pdf_report {
  my ($class, $file) = validate_pos(@_,
    { type => SCALAR },
    { type => SCALAR },
  );

  return _validate($file, 1);
}

sub _validate {
  my ($file, $create_log_as_pdf) = validate_pos(@_,
    { type => SCALAR,  required => 1 },
    { type => BOOLEAN, optional => 1, default => 0 },
  );

  $file = File::Spec->rel2abs($file);

  if (!-f $file) {
    return {
      result  => RES_INPUT_ERROR(),
      valid   => 0,
      message => t8('The invoice file #1 could not be read.', $file),
    };
  }

  my $applications = $::lx_office_conf{applications} || {};
  my $java         = $applications->{java};
  my $jar          = $applications->{mustang_jar};

  if (!$java || !$jar || !-f $jar) {
    return {
      result  => RES_NOT_CONFIGURED(),
      valid   => 0,
      message => t8('The Mustang validator is not configured.'),
    };
  }

  my @cmd = ($java, '-jar', $jar, '--action', 'validate', '--source', $file);
  my ($out, $err, $run_ok, $session_file);

  if ($create_log_as_pdf) {
    # if mustang creates a pdf, we need to change into a temp dir first
    my $cwd = getcwd();
    my $userspath = SL::System::Process::exe_dir() . "/" . $::lx_office_conf{paths}->{userspath};
    my $temp_dir = File::Temp->newdir("mustang-XXXXXX", DIR => $userspath);

    push @cmd, '--log-as-pdf';

    chdir($temp_dir->dirname);
    $run_ok = eval { IPC::Run::run(\@cmd, \undef, \$out, \$err); 1 };
    chdir($cwd);

    $session_file = _store_pdf_report($file, $temp_dir->dirname);
  } else {
    $run_ok = eval { IPC::Run::run(\@cmd, \undef, \$out, \$err); 1 };
  }

  my $exit_status = $?;
  my $exit_code   = $exit_status >> 8;

  if (!$run_ok) {
    return {
      result  => RES_VALIDATOR_ERROR(),
      valid   => 0,
      message => t8('The Mustang validator could not be started: #1', $@),
    };
  }

  my $parsed = _parse_report($out);

  if (!$parsed) {
    return {
      result  => RES_VALIDATOR_ERROR(),
      valid   => 0,
      message => t8('The Mustang validator did not return a parseable validation report (exit code #1).', $exit_code),
    };
  }

  my $valid;
  if (defined $parsed->{valid}) {
    $valid = $parsed->{valid};
  } elsif (@{ $parsed->{errors} }) {
    $valid = 0;
  } else {
    $valid = 1;
  }

  my %result = (
    result     => $valid ? RES_OK() : RES_INVALID(),
    valid      => !!$valid,
    message    => $valid ? t8('The invoice is valid according to the Mustang validator.')
                         : t8('The invoice is not valid according to the Mustang validator.'),
    errors     => $parsed->{errors},
    warnings   => $parsed->{warnings},
    notices    => $parsed->{notices},
    exit_code  => $exit_code,
  );

  if ($create_log_as_pdf) {
    $result{pdf_report} = $session_file;
    $result{message} .= ' ' . t8('The validation was performed, but the PDF report could not be stored.') if !$session_file;
  }

  return \%result;
}

sub _parse_report {
  my ($stdout) = @_;

  return unless $stdout;

  my $dom = eval { XML::LibXML->load_xml(string => $stdout, expand_entities => 0) };
  return unless $dom;

  my (@errors, @warnings, @notices);

  for my $node ($dom->findnodes('//messages/*')) {
    my $name = $node->localname;
    next unless $name =~ /^(?:error|warning|notice)$/;

    my %attrs = map { $_->getName => $_->getValue } $node->attributes;
    my %entry = ( %attrs, text => $node->textContent // '' );

    if ($name eq 'error') {
      push @errors, \%entry;
    } elsif ($name eq 'warning') {
      push @warnings, \%entry;
    } else {
      push @notices, \%entry;
    }
  }

  my $valid = !@errors;
  my @summaries = $dom->findnodes('//validation/summary');
  if (@summaries) {
    for my $summary (@summaries) {
      my $status = $summary->getAttribute('status') // '';
      if ($status ne 'valid') {
        $valid = 0;
        last;
      }
    }
  }

  return { valid => $valid, errors => \@errors, warnings => \@warnings, notices => \@notices };
}

sub _store_pdf_report {
  my ($input_file, $temp_dir) = @_;

  my (undef, undef, $input_name) = File::Spec->splitpath($input_file);
  my $base = $input_name;
  $base =~ s/\.[^.]*$//;

  my $pdf_path = File::Spec->catfile($temp_dir, $base . '_result.pdf');
  return unless -f $pdf_path;

  return eval { SL::SessionFile->move_from_file($pdf_path) };
}

1;
__END__

=pod

=encoding utf8

=head1 NAME

SL::ZUGFeRD::MustangValidator - Validate ZUGFeRD/Factur-X/XRechnung invoices with the mustangproject validator

=head1 SYNOPSIS

  use SL::ZUGFeRD::MustangValidator;

  # only boolean check
  my $ok = SL::ZUGFeRD::MustangValidator->is_valid('invoice.xml');

  # returns parsed report
  my $res = SL::ZUGFeRD::MustangValidator->validate('invoice.pdf');

  # returns rparsed report including a L<SL::SessionFile> of the pdf report
  my $res = SL::ZUGFeRD::MustangValidator->validate_with_pdf_report('invoice.xml');

=head1 DESCRIPTION

This is awrapper around the mustangproject validator for validating
ZUGFeRD invoices.

The underlying validator is a java project that generates XML reports and
optionally generates a report pdf. This module parses the XML into a perlish
data structure and moves the report pdf to a L<SL::SessionFile>.

=head1 CONFIGURATION

This module must be configured in the system config file C<config/kivitendo.conf>.

The mustang validator must be obtained from https://github.com/ZUGFeRD/mustangproject/releases
and configured as C<applications.mustang_jar>. A java runtime must be configured in C<applications.java>:

  [applications]
  java = java
  mustang_jar = /path/to/Mustang-CLI-<version>.jar

If either value is missing or the jar file does not exist, the
methods return a result with C<result> set to C<RES_NOT_CONFIGURED>
instead of dying.

=head1 FUNCTIONS

=over 4

=item C<is_valid %params>

Syntactic sugar for: C<< !!validate(...)->{is_valid} >>

=item C<validate %params>

Runs the validator and returns a hash reference with the parsed
validation report.

=item C<validate_with_pdf_report %params>

Like C<validate>, but additionally generates a PDF log of the validation
and stores it as a C<SL::SessionFile> named after
the input file (C<< <input basename>_result.pdf >>).

=back

=head2 Result structure

=over 4

=item C<result>

Enum value indicating status. Always set. Possible values:

=over 4

=item C<RES_OK> - the invoice is valid

=item C<RES_INVALID> - the invoice is not valid

=item C<RES_VALIDATOR_ERROR> - the validator could not be started
or did not return a parseable report

=item C<RES_NOT_CONFIGURED> - java or mustang_jar is not configured

=item C<RES_INPUT_ERROR> - the input file does not exist

=back

=item C<valid>

Truish if the invoice is valid, falsish on error or if not valid. Always set.

=item C<message>

A translated user facing string explaining the result code.

=item C<errors>

Array ref of errors returned from validation.
Only set if result is C<RES_OK> or C<RES_INVALID>.

=item C<warnings>

Array ref of warnings returned from validation.
Only set if result is C<RES_OK> or C<RES_INVALID>.

=item C<notices>

Array ref of notices returned from validation.
Only set if result is C<RES_OK> or C<RES_INVALID>.

=item C<exit_code>

The exit code returned by the mustang validator.
Only set if result is C<RES_OK> or C<RES_INVALID>.

=item C<pdf_report>

L<SL::SessionFile> containing the generated pdf report.
Only set if result is C<RES_OK> or C<RES_INVALID>.
Only set if the called with C<validate_with_pdf_report>.

=back

=head2 Errors, Warnings, Notices format

A report element returned by Mustang looks like this:

  <notice type="27" location="/Q{urn:un:unece:uncefact:data:standard:CrossIndustryInvoice:100}CrossIndustryInvoice[1]" criterion="rsm:SupplyChainTradeTransaction/ram:ApplicableHeaderTradeAgreement/ram:BuyerReference[boolean(normalize-space(.))]">[BR-DE-15] Das Element "Buyer reference" (BT-10) muss übermittelt werden. ([ID BR-DE-15] from /xslt/XR_30/XRechnung-CII-validation.xsl)</notice>

It will be translated into

  {
    type => 27,
    location => "/Q{urn:un:unece:uncefact...",
    criterion => "rsm:SupplyChainTradeTransaction/...",
    text => "[BR-DE-15] Das Element "Buyer reference" (BT-10)...",
  }

=head1 BUGS

None yet. :)

=head1 AUTHOR

Sven Schöling E<lt>s.schoeling@googlemail.deE<gt>

=cut
