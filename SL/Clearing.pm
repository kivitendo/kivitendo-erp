package SL::Clearing;

use strict;
use warnings;

use SL::DB::Employee;
use SL::DB::Cleared;
use SL::DB::ClearedGroup;
use SL::DBUtils;

sub create_cleared_group {
  my ($acc_trans_ids) = @_;

  my @acc_trans_ids = @$acc_trans_ids;

  die "need at least 2 acc_trans entries" unless scalar @acc_trans_ids > 1;

  my $db = SL::DB->client;

  $db->with_transaction(sub {
    # check that
    # * sum of selected acc_trans amounts is 0
    # * there is more than 1 acc_trans
    # * they are all for the same chart
    # * and the chart is configured for clearing
    # * none of the transactions have been cleared yet
    #
    # to save db calls or later calculations in code, do this is all with one query

    my $query = <<SQL;
with selected_acc_trans as (
  select a.amount, a.chart_id,
         c.clearing,
         cl.cleared_group_id
    from acc_trans a
         left join chart c on (c.id = a.chart_id)
         left join cleared cl on (cl.acc_trans_id = a.acc_trans_id)
   where a.acc_trans_id = any(?)
),
sum_and_count as (
  select count(amount) as count,
         sum(amount)   as sum
    from selected_acc_trans
),
all_transactions_uncleared as (
  select case when count(*) > 0
              then false
              else true
              end as all_transactions_uncleared
    from selected_acc_trans
   where cleared_group_id is not null
),
distinct_charts as (
  select count(distinct chart_id) as number_of_distinct_charts
    from selected_acc_trans
),
all_charts_have_clearing as (
  select case when count(*) > 0
              then false
              else true
              end as all_charts_have_clearing
    from selected_acc_trans
   where clearing is false
)
select ( select sum from sum_and_count ),
       ( select count from sum_and_count ),
       ( select all_transactions_uncleared from all_transactions_uncleared ),
       ( select number_of_distinct_charts from distinct_charts ),
       ( select all_charts_have_clearing from all_charts_have_clearing )
SQL
    my ($sum, $count, $all_transactions_uncleared, $number_of_distinct_charts, $all_charts_have_clearing)
      = selectfirst_array_query($::form, $db->dbh, $query, \@acc_trans_ids);

    die "clearing error: no acc_trans selected" unless $count;
    die "clearing error: need to select more than one transaction" unless $count > 1;
    die "clearing error: sum isn't 0" unless $sum == 0;
    die "clearing error: some bookings have already been cleared" unless $all_transactions_uncleared;
    die "clearing error: all bookings must be for the same chart" unless $number_of_distinct_charts == 1;
    die "clearing error: can only clear bookings for charts that are configured for clearing" unless $all_charts_have_clearing;

    my $cg = SL::DB::ClearedGroup->new(
      employee_id => SL::DB::Manager::Employee->current->id,
    )->save;

    foreach my $acc_trans_id ( @acc_trans_ids ) {
      SL::DB::Cleared->new(
        acc_trans_id     => $acc_trans_id,
        cleared_group_id => $cg->id,
      )->save;
    }
    return $cg;
  }) or do {
    die "error while saving cleared_group: " . $@;
  };
}

sub remove_cleared_group {
  my ($cleared_group_id) = @_;

  my $result = SL::DB::ClearedGroup->new(id => $cleared_group_id)->delete;
  $result ? return 1 : die "error while deleting cleared_group";
}

sub load_chart_transactions {
  my ($params) = @_;

  die "missing chart_id param" unless $params->{chart_id} || $params->{cleared_group_id};
  my $dbh = SL::DB->client->dbh;

  my %params = %{$params};

  # all bookings of one cleared group, no further filters
  if ( $params{"cleared_group_id"} ) {
    return selectall_hashref_query($::form, $dbh, _bookings_query('cl.cleared_group_id = ?'), $params{"cleared_group_id"});
  }

  my @sql_params = delete $params{"chart_id"};

  my $WHERE = '';

  # only load cleared bookings if this is explicitly desired
  if ( $params{"load_cleared"} ) {
    delete $params{"load_cleared"};
  } else {
    $WHERE .= ' and cl.cleared_group_id is null ';
  };

  if ( $params{"fromdate"} && ref($params{"fromdate"}) eq 'DateTime' ) {
    push(@sql_params, delete $params{"fromdate"});
    $WHERE .= ' and a.transdate >= ? '
  }

  if ( $params{"todate"} && ref($params{"todate"}) eq 'DateTime' ) {
    push(@sql_params, delete $params{"todate"});
    $WHERE .= ' and a.transdate <= ? '
  }

  my $PROJECT_WHERE = '';
  if ( $params{"project_id"} ) {
    $PROJECT_WHERE = ' and coalesce(a.project_id, ap.globalproject_id, ar.globalproject_id) = ? ';
    push(@sql_params, delete $params{"project_id"});
  }

  my $DEPARTMENT_WHERE = '';
  if ( $params{"department_id"} ) {
    $DEPARTMENT_WHERE = ' and coalesce(ap.department_id, ar.department_id, gl.department_id) = ? ';
    push(@sql_params, delete $params{"department_id"});
  }

  # limit number of transactions to be loaded, so you don't overwhelm the
  # interface if you forget to set dates
  my $LIMIT = $params{limit} && $params{limit} =~ m/^\d+$/ ? $params{limit} : 1500;

  my $sql = _bookings_query("c.id = ? $WHERE $PROJECT_WHERE $DEPARTMENT_WHERE", "limit $LIMIT");

  selectall_hashref_query($::form, $dbh, $sql, @sql_params);
}

sub _bookings_query {
  my ($where, $limit) = @_;
  $limit //= '';

  return <<"SQL";
select a.acc_trans_id,
       a.trans_id,
       a.itime,
       a.amount, a.transdate,
       coalesce(ar.invoice, ap.invoice, false) as invoice,
       case when a.amount > 0 then a.amount      else null end as credit,
       case when a.amount < 0 then a.amount * -1 else null end as debit,
       c.accno, c.description,
       p.id as project_id, p.projectnumber, p.description as projectdescription,
       case when cl.acc_trans_id is not null then true else false end as cleared,
       cl.cleared_group_id,
       e.name as employee,
       e.id as employee_id,
       coalesce(gl.reference, ar.invnumber, ap.invnumber) as reference,
       case when gl.id is not null then 'gl'
            when ar.id is not null then 'ar'
                                   else 'ap'
            end as record_type,
       gegen_chart_accnos.accnos as gegen_chart_accnos
  from acc_trans a
       left join chart c on (c.id = a.chart_id)
       left join gl on (gl.id = a.trans_id)
       left join ar on (ar.id = a.trans_id)
       left join ap on (ap.id = a.trans_id)
       left join project p on (p.id = coalesce(a.project_id, ap.globalproject_id, ar.globalproject_id))
       left join employee e on (coalesce(gl.employee_id, ar.employee_id, ap.employee_id) = e.id)
       left join cleared cl on (cl.acc_trans_id = a.acc_trans_id)
       left join lateral (
                           select string_agg(chart.accno, ', ' ) as accnos
                             from acc_trans
                                  left join chart on (chart.id = acc_trans.chart_id)
                            where trans_id = a.trans_id and acc_trans_id != a.acc_trans_id
                              and sign(a.amount) != sign(amount)  -- ignore charts of opposite sign
                         ) gegen_chart_accnos on true
 where $where
order by a.transdate, a.acc_trans_id
$limit
SQL
}

1;

__END__

=pod

=encoding utf8

=head1 NAME

SL::Clearing - Clearing of bookings on a chart

=head1 SYNOPSIS

  # load all uncleared bookings of a chart
  my $bookings = SL::Clearing::load_chart_transactions({
    chart_id => $chart->id,
    fromdate => DateTime->new(year => 2025, month => 1, day => 1),
  });

  # clear some bookings whose amounts sum up to 0
  my $cleared_group = SL::Clearing::create_cleared_group([ 12, 13, 14 ]);

  # undo the clearing
  SL::Clearing::remove_cleared_group($cleared_group->id);

=head1 OVERVIEW

On charts that are used as temporary or transit accounts (e.g.
"Durchlaufende Posten", "Geldtransit") the bookings should add up to 0
over time. Clearing means grouping bookings of such a chart whose amounts
add up to 0 and marking them as done. This makes it easy to find the
bookings that don't have a matching counterpart yet.

Clearing has to be enabled for each chart individually (C<chart.clearing>).

A group of cleared bookings is stored in C<cleared_group> (who cleared it
and when), the bookings belonging to it in C<cleared>. An C<acc_trans>
entry can only belong to one cleared group.

When a cleared booking is deleted, or its amount or chart is changed, a
database trigger dissolves the whole cleared group, as the clearing isn't
valid anymore. See L</INTERPLAY WITH OTHER PARTS OF KIVITENDO> for the
actions that do this.

=head1 FUNCTIONS

=over 4

=item C<create_cleared_group $acc_trans_ids>

Creates a new cleared group for the C<acc_trans> entries given as an array
ref of C<acc_trans_id>s. The current employee is saved as the one who
cleared the bookings.

Dies unless there are at least two bookings, their amounts add up to 0,
they all belong to the same chart, that chart is enabled for clearing and
none of the bookings has been cleared yet.

Returns the new L<SL::DB::ClearedGroup> object.

=item C<remove_cleared_group $cleared_group_id>

Deletes the cleared group and thereby undoes the clearing of all of its
bookings.

=item C<load_chart_transactions \%params>

Returns an array ref of hash refs with the bookings of a chart or of a
cleared group, ordered by transaction date. Each entry contains the
booking's amount, debit/credit, transdate, reference, record type
(C<gl>, C<ar>, C<ap>), whether it is an invoice, employee, project, the
cleared group (if any) and the account numbers of the contra charts.

Parameters:

=over 2

=item * C<chart_id> - the chart whose bookings are loaded

=item * C<cleared_group_id> - instead of C<chart_id>: all bookings of this
cleared group, regardless of the other parameters

=item * C<fromdate>, C<todate> - optional L<DateTime> objects

=item * C<project_id>, C<department_id> - optional filters

=item * C<load_cleared> - also return bookings that have already been
cleared. Only uncleared bookings are returned by default.

=item * C<limit> - maximum number of bookings, defaults to 1500

=back

=back

=head1 INTERPLAY WITH OTHER PARTS OF KIVITENDO

Two triggers on C<acc_trans> (see F<sql/Pg-upgrade2/charts_cleared.sql>)
delete the cleared group of a booking when the booking is deleted or when
its C<amount> or C<chart_id> changes. Deleting the group deletes all of its
entries in C<cleared> as well (C<ON DELETE CASCADE>), so all bookings of the
group are open again.

These actions dissolve cleared groups, because they delete bookings:

=over 2

=item * posting an AR/AP transaction or an invoice again: all of its
bookings are deleted and created anew

=item * deleting an AR/AP transaction or an invoice

=item * posting the payments of an AR/AP transaction or an invoice again:
all of its payment bookings are deleted and created anew, so the groups of
all of its payment bookings are dissolved, not only the one of a changed
payment

=item * undoing the assignment of a bank transaction: the bookings created
by the assignment are deleted

=back

These actions don't dissolve cleared groups:

=over 2

=item * cancelling (storno) a transaction or an invoice: the bookings are
copied to a new record with reversed signs, the original bookings stay as
they are. The new bookings are open and have to be cleared separately.

=item * changing other columns of a booking, e.g. memo, project or date,
without posting the record again

=back

General ledger transactions with cleared bookings can't be posted again,
cancelled or deleted in the general ledger form until the clearing has been
undone.

=head1 AUTHOR

G. Richardson E<lt>grichardson@kivitec.deE<gt>

=cut
