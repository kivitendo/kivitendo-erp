# This file has been auto-generated only because it didn't exist.
# Feel free to modify it at will; it will not be overwritten automatically.

package SL::DB::Cleared;

use strict;

use SL::DB::MetaSetup::Cleared;
use SL::DB::Manager::Cleared;

__PACKAGE__->meta->initialize;

1;
__END__

=pod

=encoding utf8

=head1 NAME

SL::DB::Cleared - Rose model for the bookings of a cleared group (table
"cleared")

=head1 DESCRIPTION

Each row assigns one C<acc_trans> entry to a L<SL::DB::ClearedGroup>. An
C<acc_trans> entry can belong to at most one cleared group
(C<acc_trans_id> is unique). The rows are deleted together with their
cleared group.

Create and delete cleared groups with L<SL::Clearing>, which checks that
the bookings may be cleared together.

=head1 AUTHOR

G. Richardson E<lt>grichardson@kivitec.deE<gt>

=cut
