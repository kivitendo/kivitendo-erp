use Test::More;

use strict;

use lib 't';

use_ok 'Support::TestSetup';

use SL::DB;
use SL::DBUtils qw(selectall_array_query);

Support::TestSetup::login();

####
# check if all record types are in enum for file object types
####

my $query;
my $dbh          = SL::DB->client->dbh;
my @record_types = ();

$query = 'SELECT UNNEST(ENUM_RANGE(NULL::order_types))';
push @record_types, selectall_array_query($::form, $dbh, $query);

$query = 'SELECT UNNEST(ENUM_RANGE(NULL::delivery_order_types))';
push @record_types, selectall_array_query($::form, $dbh, $query);

$query = 'SELECT UNNEST(ENUM_RANGE(NULL::invoice_types))';
push @record_types, selectall_array_query($::form, $dbh, $query);

$query = 'SELECT UNNEST(ENUM_RANGE(NULL::purchase_invoice_types))';
push @record_types, selectall_array_query($::form, $dbh, $query);

$query = 'SELECT UNNEST(ENUM_RANGE(NULL::reclamation_types))';
push @record_types, selectall_array_query($::form, $dbh, $query);

$query = 'SELECT UNNEST(ENUM_RANGE(NULL::file_object_types))';
my @file_object_types = selectall_array_query($::form, $dbh, $query);

my %file_object_types = map { $_ => 1 } @file_object_types;

foreach my $record_type (@record_types) {
  ok $file_object_types{$record_type}, "record type '$record_type' is in file object types";
}

####

done_testing;

1;

# set emacs to perl mode
# Local Variables:
# mode: perl
# End:
