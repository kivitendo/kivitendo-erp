#!/usr/bin/perl

use strict;
use lib 't';
use File::Find;
use File::Slurp;
use Test::More;

my %os_defined_key_combinations = (
  'alt+L' => 'macOS / MacBook keyboard symbol `@`',
);

sub test_file_content {
  my ($file)  = @_;
  my $content = read_file($file);

  while ($content =~ m{accesskey\s*=>\s*["']([^"']*)["']}g) {
    my $err = $os_defined_key_combinations{$1} // '';
    ok(!$err, "$file: OS defined keyboard shortcut used as accesskey: `$1` is $err");
  }
}

my @files        = glob('*.pl');
find(sub { push(@files, $File::Find::name) if $_ =~ /\.pm$/;   }, 'SL');
find(sub { push(@files, $File::Find::name) if $_ =~ /\.pl$/;   },  qw(bin/mozilla));

test_file_content($_) for @files;

done_testing();
