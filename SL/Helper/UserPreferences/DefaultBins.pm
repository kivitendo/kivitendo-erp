package SL::Helper::UserPreferences::DefaultBins;

use strict;
use parent qw(Rose::Object);

use Carp;
use List::MoreUtils qw(none);
use SL::DB::Bin;

use SL::Helper::UserPreferences;

use Rose::Object::MakeMethods::Generic (
  'scalar --get_set_init' => [ qw(user_prefs) ],
);

sub get_transfer_mobile_dest_bin_id {
  my $bin_id = $_[0]->user_prefs->get('transfer_mobile_dest_bin_id');

  # Return undef if bin does not exists (anymore);
  if ($bin_id && !SL::DB::Manager::Bin->get_all_count(where => [id => $bin_id])) {
    $bin_id = undef;
  }

  return $bin_id;
}

sub store_transfer_mobile_dest_bin_id {
  $_[0]->user_prefs->store('transfer_mobile_dest_bin_id', $_[1]);
}

sub init_user_prefs {
  SL::Helper::UserPreferences->new(
    namespace => $_[0]->namespace,
  )
}

# read only stuff
sub namespace     { 'DefaultBins' }
sub version       { 1 }

1;

__END__

=pod

=encoding utf-8

=head1 NAME

SL::Helper::UserPreferences::DefaultBins - preferences intended
to store user settings for default bins.
Currently only used for the destination bin for the mobile transfer.

=head1 SYNOPSIS

  use SL::Helper::UserPreferences::DefaultBins;
  my $prefs = SL::Helper::UserPreferences::DefaultBins->new();

  $prefs->store_transfer_mobile_dest_bin($bin_id);
  my $bin_id = $prefs->get_transfer_mobile_dest_bin;

=head1 DESCRIPTION

This module manages storing the user's choise for settings for
default bins
For now it can be choosen if an entry is done by entering start and
end time or a date and a duration.

Since bins belong to one specific warehouse, it is sufficient to simply
only store the bin_id.

=head1 BUGS

None yet :)

=head1 AUTHOR

Bernd Bleßmann E<lt>bernd@kivitendo-premium.deE<gt>

=cut
