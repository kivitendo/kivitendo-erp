package SL::DB::Helper::PDF_A;

use strict;

use parent qw(Exporter);
our @EXPORT = qw(create_pdf_a_print_options);

use Carp;
use Template;

sub _create_xmp_data {
  my ($self, %params) = @_;

  my $template = Template->new({
    INTERPOLATE  => 0,
    EVAL_PERL    => 0,
    ABSOLUTE     => 1,
    PLUGIN_BASE  => 'SL::Template::Plugin',
    ENCODING     => 'utf8',
  }) || croak;

  my $output = '';
  $template->process(SL::System::Process::exe_dir() . '/templates/pdf/pdf_a_metadata.xmp', \%params, \$output) || croak $template->error;

  return $output;
}

sub create_pdf_a_print_options {
  my ($self, %params) = @_;

  require SL::DB::Language;

  my $language_code  = $self->can('language_id') && $self->language_id ? SL::DB::Language->load_cached($self->language_id)->iso_639_1_language_code : undef;
  $language_code   ||= 'de';
  my %pdf_lang_codes = (de => 'de-DE', en => 'en-US');
  my $pdf_language   = $pdf_lang_codes{$language_code} or die 'unknown PDF-A language code';
  my $author         = do {
    no warnings 'once';
    $::instance_conf->get_company
  };

  my $timestamp =  DateTime->now_local->strftime('%Y-%m-%dT%H:%M:%S%z');
  $timestamp    =~ s{(..)$}{:$1};

  my $zugferd_xmp_data = $params{zugferd_xmp_data};
  $zugferd_xmp_data ||= {
        conformance_level  => 'EXTENDED',
        document_file_name => 'factur-x.xml',
        document_type      => 'INVOICE',
        version            => '1.0',
  };

  return {
    version                => '3b',
    xmp                    => _create_xmp_data(
      $self,
      pdf_a_version        => '3',
      pdf_a_conformance    => 'B',
      producer             => 'pdfTeX',
      timestamp            => $timestamp, # 2019-11-05T15:26:20+01:00
      meta_data            => {
        title              => $self->displayable_name,
        author             => $author,
        language           => $pdf_language,
      },
      zugferd              => $zugferd_xmp_data,
    ),
  };
}

1;
