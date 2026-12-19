package SL::Controller::Clearing;

use strict;

use parent qw(SL::Controller::Base);

use SL::Clearing;
use SL::Helper::DateTime;
use SL::DB::Chart;
use SL::DB::ClearedGroup;
use SL::DB::Department;
use SL::DB::GLTransaction;
use SL::DB::Invoice;
use SL::DB::PurchaseInvoice;
use SL::DBUtils qw(selectall_array_query);
use SL::Helper::Flash qw(flash);
use SL::Locale::String qw(t8);
use SL::Presenter::EscapedText qw(escape);

use List::MoreUtils qw(any uniq);
use Scalar::Util qw(blessed);

use Rose::Object::MakeMethods::Generic (
  'scalar'                => [ qw(chart fromdate todate project_id department_id load_cleared) ],
  'scalar --get_set_init' => [ qw(all_departments limit invalid_dates) ],
);

__PACKAGE__->run_before('check_auth');

#
# actions
#

sub action_form {
  my ($self) = @_;

  $self->parse_filter;

  if ($self->chart && !$self->chart->clearing) {
    return $self->render('clearing/chart_missing', title => t8('Clear bookings'));
  }

  flash('error', $_) for $self->invalid_date_messages;

  $self->setup_form_action_bar;
  $::request->layout->use_javascript('kivi.Clearing.js');

  $self->render('clearing/form', title => t8('Clear bookings'));
}

sub action_list {
  my ($self) = @_;

  $self->parse_filter;

  if (!$self->chart) {
    return $self->js
      ->html('#clearing_list', '')
      ->flash('error', t8('No chart selected'))
      ->render;
  }

  if (!$self->chart->clearing) {
    return $self->js
      ->html('#clearing_list', '')
      ->flash('error', t8('Clearing is not enabled for this chart.'))
      ->render;
  }

  if (@{ $self->invalid_dates }) {
    $self->js->html('#clearing_list', '');
    $self->js->flash('error', $_) for $self->invalid_date_messages;
    return $self->js->render;
  }

  my $bookings = SL::Clearing::load_chart_transactions({
    chart_id      => $self->chart->id,
    fromdate      => $self->fromdate,
    todate        => $self->todate,
    project_id    => $self->project_id,
    department_id => $self->department_id,
    load_cleared  => $self->load_cleared,
    limit         => $self->limit + 1,
  });

  my $limit_exceeded = @$bookings > $self->limit;
  splice @$bookings, $self->limit if $limit_exceeded;

  my $html = $self->render('clearing/_list', { output => 0 },
    bookings => $bookings,
    sums     => $self->prepare_bookings($bookings),
  );

  $self->js
    ->html('#clearing_list', $html)
    ->run('kivi.Clearing.init_list');

  $self->js->flash('warning', t8('Only the first #1 bookings are shown. Please narrow down the filter.', $self->limit))
    if $limit_exceeded;

  $self->js->render;
}

sub action_create_cleared_group {
  my ($self) = @_;

  my @acc_trans_ids = uniq grep { m/^\d+$/ } @{ $::form->{acc_trans_ids} || [] };

  my $cleared_group = eval { SL::Clearing::create_cleared_group(\@acc_trans_ids) };
  if (!$cleared_group) {
    my $error = $@;

    # the user can do something about these, e.g. reload the list
    if (blessed($error) && $error->isa('SL::X::FormError')) {
      return $self->js->flash('error', $::locale->quote_special_chars('html', $error->error))->render;
    }

    $::lxdebug->message(LXDebug::WARN(), "Clearing: $error");
    return $self->js->flash('error', t8('The bookings could not be cleared.'))->render;
  }

  $self->js
    ->run('kivi.Clearing.mark_cleared', $cleared_group->id, \@acc_trans_ids)
    ->flash('info', t8('Cleared bookings'))
    ->render;
}

sub action_show_cleared_group {
  my ($self) = @_;

  my $cleared_group = $self->load_cleared_group;
  my $bookings      = SL::Clearing::load_chart_transactions({ cleared_group_id => $cleared_group->id });

  $self->render('clearing/_cleared_group', { layout => 0 },
    cleared_group => $cleared_group,
    cleared_at    => $::locale->format_date_object($cleared_group->itime, precision => 'seconds'),
    bookings      => $bookings,
    sums          => $self->prepare_bookings($bookings),
  );
}

sub action_remove_cleared_group {
  my ($self) = @_;

  my $cleared_group = $self->load_cleared_group;
  my $id            = $cleared_group->id;

  if (!eval { SL::Clearing::remove_cleared_group($id); 1 }) {
    $::lxdebug->message(LXDebug::WARN(), "Clearing: $@");
    return $self->js->flash('error', t8('The clearing could not be undone.'))->render;
  }

  $self->js
    ->dialog->close('#clearing_group_dialog')
    ->run('kivi.Clearing.mark_uncleared', $id)
    ->flash('info', t8('Removed cleared group'))
    ->render;
}

#
# filters
#

sub check_auth {
  $::auth->assert('general_ledger');
}

#
# helpers
#

sub init_all_departments { SL::DB::Manager::Department->get_all_sorted }

sub init_limit { 1500 }

sub init_invalid_dates { [] }

sub parse_filter {
  my ($self) = @_;

  my $filter = $::form->{filter} || {};

  # accno is used by the link from the chart's list of transactions (ca.pl)
  if ($::form->{accno}) {
    $self->chart(SL::DB::Manager::Chart->find_by(accno => $::form->{accno}));
  } elsif ($filter->{chart_id} || $::form->{chart_id}) {
    $self->chart(SL::DB::Manager::Chart->find_by(id => $filter->{chart_id} || $::form->{chart_id}));
  }

  # parse_date_to_object dies on impossible dates (e.g. 31.02.) and returns
  # undef for text that isn't a date at all. Both are reported to the user
  # instead of being ignored silently.
  foreach my $key (qw(fromdate todate)) {
    my $value = $filter->{$key} || $::form->{$key};
    next if !defined($value) || ($value eq '');

    my $date = eval { $::locale->parse_date_to_object($value) };
    if ($date) {
      $self->$key($date);
    } else {
      push @{ $self->invalid_dates }, $value;
    }
  }

  $self->project_id(   $filter->{project_id}    || $::form->{project_id});
  $self->department_id($filter->{department_id} || $::form->{department_id});
  $self->load_cleared( $filter->{load_cleared}  ? 1 : 0);
}

# flash messages are inserted as HTML, so the user's input is escaped
sub invalid_date_messages {
  my ($self) = @_;

  return map { t8('The date #1 is invalid.', $::locale->quote_special_chars('html', $_)) } @{ $self->invalid_dates };
}

# adds formatted date and record link to each booking, returns the sums
sub prepare_bookings {
  my ($self, $bookings) = @_;

  my $records = $self->load_records($bookings);

  my %sums = (debit => 0, credit => 0);
  foreach my $booking (@$bookings) {
    # dates are returned in the user's date format
    my $transdate                   = $::locale->parse_date_to_object($booking->{transdate});
    $booking->{transdate_formatted} = $transdate->to_kivitendo;
    $booking->{transdate_iso}       = $transdate->ymd;

    # the records' presenters build the links, so they lead to the same
    # forms as everywhere else (e.g. the new invoice form if it's enabled)
    my $record              = $records->{ $booking->{record_type} }->{ $booking->{trans_id} };
    $booking->{record_link} = $record ? $record->presenter->show(target => '_blank') : escape($booking->{reference});

    $sums{debit}  += $booking->{debit}  // 0;
    $sums{credit} += $booking->{credit} // 0;
  }
  $sums{balance} = $sums{credit} - $sums{debit};

  return \%sums;
}

# the records of the bookings as objects, by record type and id
sub load_records {
  my ($self, $bookings) = @_;

  my %managers = (
    gl => 'SL::DB::Manager::GLTransaction',
    ar => 'SL::DB::Manager::Invoice',
    ap => 'SL::DB::Manager::PurchaseInvoice',
  );

  my %ids;
  push @{ $ids{ $_->{record_type} } }, $_->{trans_id} for @$bookings;

  my %records;
  foreach my $type (grep { $managers{$_} } keys %ids) {
    my @ids         = uniq @{ $ids{$type} };
    $records{$type} = { map { ($_->id => $_) } @{ $managers{$type}->get_all(where => [ id => \@ids ]) } };
  }

  return \%records;
}

sub load_cleared_group {
  my ($self) = @_;

  my $cleared_group = SL::DB::Manager::ClearedGroup->find_by(id => $::form->{cleared_group_id})
    or die t8('The cleared group does not exist anymore.');

  # only groups of charts enabled for clearing may be viewed and changed
  my @chart_ids = selectall_array_query($::form, SL::DB->client->dbh, <<SQL, $cleared_group->id);
    SELECT DISTINCT a.chart_id
      FROM acc_trans a
      JOIN cleared c ON (c.acc_trans_id = a.acc_trans_id)
     WHERE c.cleared_group_id = ?
SQL
  my $charts = @chart_ids ? SL::DB::Manager::Chart->get_all(where => [ id => \@chart_ids ]) : [];
  die "invalid cleared group" if !@$charts || any { !$_->clearing } @$charts;

  return $cleared_group;
}

sub setup_form_action_bar {
  my ($self) = @_;

  for my $bar ($::request->layout->get('actionbar')) {
    $bar->add(
      action => [
        t8('Update'),
        call      => [ 'kivi.Clearing.load_list' ],
      ],
      action => [
        t8('Clear bookings'),
        id       => 'clearing_create_button',
        call     => [ 'kivi.Clearing.create_cleared_group' ],
        disabled => t8('Select at least two bookings whose amounts add up to 0.'),
      ],
      combobox => [
        action => [ t8('Booking selection') ],
        action => [
          t8('Select all shown bookings'),
          call => [ 'kivi.Clearing.select_all_visible' ],
        ],
        action => [
          t8('Reset selection'),
          call => [ 'kivi.Clearing.deselect_all' ],
        ],
        action => [
          t8('Reset column filters'),
          call => [ 'kivi.Clearing.reset_column_filters' ],
        ],
      ],
    );
  }
}

1;

__END__

=pod

=encoding utf8

=head1 NAME

SL::Controller::Clearing - User interface for clearing bookings on a chart

=head1 OVERVIEW

The page (C<action_form>) shows a filter for the chart, the period, project
and department, and the options for selecting bookings. The bookings are
loaded by C<action_list>, which renders the table and inserts it into the
page via L<SL::ClientJS>. Selecting, filtering, sorting and summing up
bookings in the table is done by F<public/js/kivi.Clearing.js> without a
round trip to the server. Clearing and undoing a clearing are separate AJAX
actions. See L<SL::Clearing> for the business logic and the database
triggers, and the user documentation (chapter "Ausziffern von Buchungen")
for the user's view.

All actions require the right C<general_ledger>.

=head1 ACTIONS

=over 4

=item C<form>

Renders the page. The chart may be given as C<accno> (used by the link in
the chart's list of transactions, F<bin/mozilla/ca.pl>), C<chart_id> or
C<filter.chart_id>; the other filters as C<fromdate>, C<todate>,
C<project_id>, C<department_id> or as C<filter.*>. If a chart is given, the
list is loaded as soon as the page is shown.

If the chart isn't enabled for clearing, a hint with a link to the chart's
settings is rendered instead. An invalid date is reported as a flash message,
and the list isn't loaded automatically.

=item C<list>

Renders the bookings of the chart according to these parameters into
C<#clearing_list> and calls C<kivi.Clearing.init_list>:

=over 2

=item * C<filter.chart_id> (or C<accno>, C<chart_id>) - required

=item * C<filter.fromdate>, C<filter.todate> - optional, in the user's date
format

=item * C<filter.project_id>, C<filter.department_id> - optional

=item * C<filter.load_cleared> - also show cleared bookings

=back

Error flash messages, with an emptied list, are returned if no chart is
given, the chart isn't enabled for clearing or a date is invalid (e.g.
C<31.02.2026> or text that isn't a date).

At most L</limit> bookings are loaded, the oldest first. A warning is shown
if there are more.

=item C<create_cleared_group>

Clears the bookings given as C<acc_trans_ids[]> (non-numeric values and
duplicates are ignored) and calls C<kivi.Clearing.mark_cleared> with the id
of the new group and the ids of the bookings. If
L<SL::Clearing/create_cleared_group> rejects the bookings (e.g. the sum
isn't 0 or a booking has been cleared meanwhile), its message is shown as an
error flash message. Other errors are written to the log, and the user sees
a general error message.

=item C<show_cleared_group>

Renders the content of the dialog showing the cleared group
C<cleared_group_id>: when and by whom it was cleared, its bookings and
their sums.

=item C<remove_cleared_group>

Undoes the clearing of the group C<cleared_group_id>, closes the dialog and
calls C<kivi.Clearing.mark_uncleared>.

=back

C<show_cleared_group> and C<remove_cleared_group> die if the group doesn't
exist anymore (e.g. because it was dissolved by a trigger) or if clearing
has been disabled for one of its charts meanwhile.

=head1 FUNCTIONS

=over 4

=item C<limit>

The maximum number of bookings in the list, 1500.

=item C<invalid_dates>

Array ref of the date filter values that couldn't be parsed by
L</parse_filter>.

=item C<parse_filter>

Reads the chart and the filters from C<$::form> into the controller. Dates
that can't be parsed are collected in L</invalid_dates> instead of dying.

=item C<prepare_bookings $bookings>

Adds the formatted date and the link to the record to each booking and
returns the sums of the bookings. The links are rendered by the records'
presenters (e.g. L<SL::Presenter::Invoice>), so they lead to the same forms
as elsewhere, e.g. to the new invoice form if it's enabled.

=item C<load_records $bookings>

Returns the records of the bookings as objects in a hash ref by record type
(C<gl>, C<ar>, C<ap>) and id, with one query per record type.

=back

=head1 AUTHOR

G. Richardson E<lt>grichardson@kivitec.deE<gt>

Max Wessendorf E<lt>m.wessendorf@ukd.deE<gt> (rewrite of the user
interface)

=cut
