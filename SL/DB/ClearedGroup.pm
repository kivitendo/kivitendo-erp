# This file has been auto-generated only because it didn't exist.
# Feel free to modify it at will; it will not be overwritten automatically.

package SL::DB::ClearedGroup;

use strict;

use SL::DB::MetaSetup::ClearedGroup;
use SL::DB::Manager::ClearedGroup;

__PACKAGE__->meta->initialize;

1;
__END__

=pod

=encoding utf8

=head1 NAME

SL::DB::ClearedGroup - Rose model for cleared groups (table "cleared_group")

=head1 DESCRIPTION

A cleared group combines bookings of one chart whose amounts add up to 0.
It stores who cleared them (C<employee_id>) and when (C<itime>). The
bookings are assigned via L<SL::DB::Cleared>.

Deleting a cleared group undoes the clearing of all of its bookings. Database
triggers delete the group as well when one of its bookings is deleted or its
amount or chart changes, see L<SL::Clearing>.

Create and delete cleared groups with L<SL::Clearing>, which checks that
the bookings may be cleared together.

=head1 AUTHOR

G. Richardson E<lt>grichardson@kivitec.deE<gt>

=cut
