use Test::More;
use Test::Exception;

use strict;
use warnings;
use utf8;

use lib 't';

use File::Basename qw(basename);
use File::Temp qw(tempfile);
use SL::SessionFile;
use Support::TestSetup;

Support::TestSetup::login();

sub _make_source {
  my ($name, $content) = @_;

  my (undef, $file) = tempfile($name, SUFFIX => '.txt', TMPDIR => 1);
  open my $fh, '>:raw', $file or die "Could not create $file: $!";
  print {$fh} $content;
  close $fh;

  return $file;
}

sub _read_raw {
  my ($file) = @_;

  open my $fh, '<:raw', $file or die "Could not read $file: $!";
  local $/;
  my $content = <$fh>;
  close $fh;

  return $content // '';
}

{
  my $source = _make_source('copy-source-XXXXXX', 'copy me');
  my $sfile  = SL::SessionFile->copy_from_file($source);

  ok $sfile->exists, 'copy_from_file creates a session file';
  ok -f $source, 'copy_from_file leaves the source file in place';
  is _read_raw($sfile->file_name), 'copy me', 'copy_from_file copies the content';
  is basename($sfile->file_name), basename($source), 'copy_from_file defaults to the source base name';
}

{
  my $source = _make_source('move-source-XXXXXX', 'move me');
  my $sfile  = SL::SessionFile->move_from_file($source, 'moved.txt');

  ok $sfile->exists, 'move_from_file creates a session file';
  ok !-f $source, 'move_from_file removes the source file';
  is _read_raw($sfile->file_name), 'move me', 'move_from_file moves the content';
  like $sfile->file_name, qr/moved\.txt$/, 'move_from_file uses the given file name';
}

{
  throws_ok { SL::SessionFile->copy_from_file('t/does-not-exist.txt') }
    qr/does not exist/, 'copy_from_file dies for a missing source';
  throws_ok { SL::SessionFile->move_from_file('t/does-not-exist.txt') }
    qr/does not exist/, 'move_from_file dies for a missing source';
}

$::auth->destroy_session;

done_testing;
