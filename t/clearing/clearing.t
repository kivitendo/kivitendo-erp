use strict;
use Test::More;

use lib 't';
use Support::TestSetup;
use Test::Exception;

use SL::DB::Chart;
use SL::DB::TaxKey;
use SL::DB::GLTransaction;
use SL::DB::Cleared;
use SL::DB::ClearedGroup;

use SL::DBUtils qw(selectall_hashref_query selectall_array_query);
use SL::Dev::Record qw(create_sales_invoice create_ap_transaction);
use SL::Clearing;
use SL::Controller::Clearing;
use SL::Helper::Flash;
use SL::Locale::String qw(t8);

Support::TestSetup::login();

my (%orig_clearing, @clearing_charts);
clear_up();

my $cash                 = SL::DB::Manager::Chart->find_by( description => 'Kasse');
my $bank                 = SL::DB::Manager::Chart->find_by( description => 'Bank' );
my $durchlaufende_posten = SL::DB::Manager::Chart->find_by( description => 'Durchlaufende Posten' ) // die "no chart durchlaufende Posten";
my $geldtransit          = SL::DB::Manager::Chart->find_by( description => 'Geldtransit' )          // die "no chart Geldtransit";

@clearing_charts = ($durchlaufende_posten, $geldtransit);
foreach my $chart (@clearing_charts) {
  $orig_clearing{$chart->id} = $chart->clearing;
  $chart->clearing(1);
  $chart->save(changes_only => 1);
}
my $tax_0 = SL::DB::Manager::Tax->find_by(taxkey => 0, rate => 0.00);

my $dbh = SL::DB->client->dbh;

my $expected_cleared_entries = 0;

#
# create_cleared_group and remove_cleared_group
#

quick_gl($durchlaufende_posten, 550, $bank,                 550, "abc");
quick_gl($cash,                 100, $durchlaufende_posten, 100, "abc");
quick_gl($cash,                 450, $durchlaufende_posten, 450, "abc");

my ($cg_abc, $entries) = create_cleared_for_chart_and_reference($durchlaufende_posten, "abc");
$expected_cleared_entries += $entries;

isa_ok($cg_abc, 'SL::DB::ClearedGroup', 'create_cleared_group returns the cleared group');
is($cg_abc->employee_id, SL::DB::Manager::Employee->current->id, 'cleared group belongs to the current employee');
is(SL::DB::Manager::Cleared->get_all_count(), $expected_cleared_entries, "$expected_cleared_entries cleared entries after creating cleared_group abc ok");

clearing_fails_ok(sub { create_cleared_for_chart_and_reference($durchlaufende_posten, "abc") }, 'Some of the selected bookings have already been cleared. Please reload the list.', 'clearing already cleared bookings fails');
is(SL::DB::Manager::Cleared->get_all_count(), $expected_cleared_entries, "$expected_cleared_entries cleared entries after failing cleared_group abc ok");

quick_gl($durchlaufende_posten, 55, $bank,                 55, "xyz");
quick_gl($cash,                 55, $durchlaufende_posten, 55, "xyz");
my $cg_xyz;
($cg_xyz, $entries) = create_cleared_for_chart_and_reference($durchlaufende_posten, "xyz");
$expected_cleared_entries += $entries;
is(SL::DB::Manager::Cleared->get_all_count(), $expected_cleared_entries, "$expected_cleared_entries cleared entries after creating cleared_group xyz");

SL::Clearing::remove_cleared_group($cg_abc->id);
$expected_cleared_entries -= 3;

is(SL::DB::Manager::Cleared->get_all_count(), $expected_cleared_entries, "$expected_cleared_entries cleared entries after unclearing group abc ok");

#
# validation
#

quick_gl($durchlaufende_posten, 30, $bank,                 30, "unbalanced");
quick_gl($cash,                 20, $durchlaufende_posten, 20, "unbalanced");
clearing_fails_ok(sub { create_cleared_for_chart_and_reference($durchlaufende_posten, "unbalanced") }, 'The amounts of the selected bookings do not add up to 0. Please reload the list.', 'clearing bookings whose sum is not 0 fails');

my @single = acc_trans_ids_for($durchlaufende_posten, "unbalanced");
clearing_fails_ok(sub { SL::Clearing::create_cleared_group([ $single[0] ]) },             'Please select at least two bookings.', 'clearing a single booking fails');
clearing_fails_ok(sub { SL::Clearing::create_cleared_group([ $single[0], $single[0] ]) }, 'Please select at least two bookings.', 'clearing the same booking twice fails');
clearing_fails_ok(sub { SL::Clearing::create_cleared_group([]) },                         'Please select at least two bookings.', 'clearing no bookings fails');
clearing_fails_ok(sub { SL::Clearing::create_cleared_group([ 999999998, 999999999 ]) },   'Some of the selected bookings do not exist anymore. Please reload the list.', 'clearing unknown bookings fails');
clearing_fails_ok(sub { SL::Clearing::create_cleared_group([ $single[0], 999999999 ]) },  'Some of the selected bookings do not exist anymore. Please reload the list.', 'clearing a booking that was deleted meanwhile fails');

# both bookings of one gl transaction: sum is 0, but different charts
quick_gl($geldtransit, 40, $durchlaufende_posten, 40, "two charts");
my @two_charts = selectall_array_query($::form, $dbh, 'SELECT acc_trans_id FROM acc_trans WHERE trans_id IN (SELECT id FROM gl WHERE reference = ?)', "two charts");
clearing_fails_ok(sub { SL::Clearing::create_cleared_group(\@two_charts) }, 'All selected bookings must belong to the same chart.', 'clearing bookings of different charts fails');

quick_gl($cash, 15, $bank, 15, "no clearing chart");
quick_gl($bank, 15, $cash, 15, "no clearing chart");
clearing_fails_ok(sub { create_cleared_for_chart_and_reference($cash, "no clearing chart") }, 'Clearing is not enabled for this chart.', 'clearing bookings of a chart not enabled for clearing fails');

is(SL::DB::Manager::Cleared->get_all_count(), $expected_cleared_entries, "$expected_cleared_entries cleared entries after failed validations ok");

# ids given twice are only cleared once
quick_gl($durchlaufende_posten, 12, $bank,                 12, "twice");
quick_gl($cash,                 12, $durchlaufende_posten, 12, "twice");
my @twice     = acc_trans_ids_for($durchlaufende_posten, "twice");
my $cg_twice  = SL::Clearing::create_cleared_group([ @twice, @twice ]);
is(SL::DB::Manager::Cleared->get_all_count(where => [ cleared_group_id => $cg_twice->id ]), 2, 'ids given twice are cleared once');
SL::Clearing::remove_cleared_group($cg_twice->id);

#
# trigger dissolving cleared groups
#

# deleting a cleared booking (e.g. when an invoice is posted again) dissolves its whole cleared group
my ($xyz_acc_trans_id) = map { $_->acc_trans_id } @{ SL::DB::Manager::Cleared->get_all(where => [ cleared_group_id => $cg_xyz->id ], limit => 1) };
$dbh->do('DELETE FROM acc_trans WHERE acc_trans_id = ?', undef, $xyz_acc_trans_id);
$expected_cleared_entries -= 2;

is(SL::DB::Manager::ClearedGroup->get_all_count(where => [ id => $cg_xyz->id ]), 0, "cleared group xyz dissolved after deleting one of its bookings");
is(SL::DB::Manager::Cleared->get_all_count(), $expected_cleared_entries, "$expected_cleared_entries cleared entries after deleting a cleared booking ok");

quick_gl($durchlaufende_posten, 70, $bank,                 70, "update");
quick_gl($cash,                 70, $durchlaufende_posten, 70, "update");
my ($cg_update) = create_cleared_for_chart_and_reference($durchlaufende_posten, "update");
my ($update_acc_trans_id) = acc_trans_ids_for($durchlaufende_posten, "update");

$dbh->do('UPDATE acc_trans SET memo = ? WHERE acc_trans_id = ?', undef, 'changed memo', $update_acc_trans_id);
is(SL::DB::Manager::ClearedGroup->get_all_count(where => [ id => $cg_update->id ]), 1, "cleared group kept after changing the memo of a cleared booking");

$dbh->do('UPDATE acc_trans SET amount = amount * 2 WHERE acc_trans_id = ?', undef, $update_acc_trans_id);
is(SL::DB::Manager::ClearedGroup->get_all_count(where => [ id => $cg_update->id ]), 0, "cleared group dissolved after changing the amount of a cleared booking");

quick_gl($durchlaufende_posten, 80, $bank,                 80, "chart change");
quick_gl($cash,                 80, $durchlaufende_posten, 80, "chart change");
my ($cg_chart_change) = create_cleared_for_chart_and_reference($durchlaufende_posten, "chart change");
my ($chart_change_acc_trans_id) = acc_trans_ids_for($durchlaufende_posten, "chart change");

$dbh->do('UPDATE acc_trans SET chart_id = ? WHERE acc_trans_id = ?', undef, $geldtransit->id, $chart_change_acc_trans_id);
is(SL::DB::Manager::ClearedGroup->get_all_count(where => [ id => $cg_chart_change->id ]), 0, "cleared group dissolved after changing the chart of a cleared booking");

#
# load_chart_transactions
#

clear_up_bookings();

my $day = DateTime->new(year => 2025, month => 3, day => 10);
quick_gl($durchlaufende_posten, 100, $bank,                 100, "load 1", $day->clone);
quick_gl($cash,                 100, $durchlaufende_posten, 100, "load 1", $day->clone->add(days => 5));
quick_gl($durchlaufende_posten,  25, $bank,                  25, "load 2", $day->clone->add(days => 10));

my $loaded = SL::Clearing::load_chart_transactions({ chart_id => $durchlaufende_posten->id });
is(scalar @$loaded, 3, 'load_chart_transactions: all uncleared bookings of the chart');

my ($credit_booking) = grep { $_->{reference} eq 'load 2' } @$loaded;
is($credit_booking->{record_type},        'gl',          'load_chart_transactions: record type');
ok(!$credit_booking->{invoice},                          'load_chart_transactions: gl booking is no invoice');
is($credit_booking->{credit} * 1,         25,            'load_chart_transactions: credit');
is($credit_booking->{debit},              undef,         'load_chart_transactions: no debit for a credit booking');
is($credit_booking->{gegen_chart_accnos}, $bank->accno,  'load_chart_transactions: contra chart');

# a contra chart booked more than once is listed once, contra charts are sorted
SL::DB::GLTransaction->new(
  taxincluded => 1,
  reference   => 'contra',
  description => '1',
  transdate   => $day->clone->add(days => 3),
)->add_chart_booking(chart => $durchlaufende_posten, credit => 100, tax_id => $tax_0->id,
)->add_chart_booking(chart => $cash,                 debit  =>  40, tax_id => $tax_0->id,
)->add_chart_booking(chart => $bank,                 debit  =>  30, tax_id => $tax_0->id,
)->add_chart_booking(chart => $cash,                 debit  =>  30, tax_id => $tax_0->id,
)->post;
my ($contra_booking) = grep { $_->{reference} eq 'contra' } @{ SL::Clearing::load_chart_transactions({ chart_id => $durchlaufende_posten->id }) };
is($contra_booking->{gegen_chart_accnos}, join(', ', sort($cash->accno, $bank->accno)), 'load_chart_transactions: each contra chart once, sorted');
SL::DB::Manager::GLTransaction->find_by(reference => 'contra')->delete;

# bookings of the year-end closing are left out
quick_gl($durchlaufende_posten, 77, $bank, 77, "year end ob", $day->clone->add(days => 4));
quick_gl($durchlaufende_posten, 78, $bank, 78, "year end cb", $day->clone->add(days => 4));
$dbh->do('UPDATE acc_trans SET ob_transaction = TRUE WHERE trans_id = (SELECT id FROM gl WHERE reference = ?)', undef, 'year end ob');
$dbh->do('UPDATE acc_trans SET cb_transaction = TRUE WHERE trans_id = (SELECT id FROM gl WHERE reference = ?)', undef, 'year end cb');
my @year_end = grep { $_->{reference} =~ m/^year end/ } @{ SL::Clearing::load_chart_transactions({ chart_id => $durchlaufende_posten->id, load_cleared => 1 }) };
is(scalar @year_end, 0, 'load_chart_transactions: bookings of the year-end closing are left out');
SL::DB::Manager::GLTransaction->find_by(reference => $_)->delete for 'year end ob', 'year end cb';

my ($cg_load) = create_cleared_for_chart_and_reference($durchlaufende_posten, "load 1");

$loaded = SL::Clearing::load_chart_transactions({ chart_id => $durchlaufende_posten->id });
is_deeply([ map { $_->{reference} } @$loaded ], [ 'load 2' ], 'load_chart_transactions: cleared bookings are hidden by default');

$loaded = SL::Clearing::load_chart_transactions({ chart_id => $durchlaufende_posten->id, load_cleared => 1 });
is(scalar @$loaded, 3, 'load_chart_transactions: load_cleared also returns cleared bookings');
is(scalar(grep { ($_->{cleared_group_id} // 0) == $cg_load->id } @$loaded), 2, 'load_chart_transactions: cleared bookings carry their cleared group');

$loaded = SL::Clearing::load_chart_transactions({
  chart_id     => $durchlaufende_posten->id,
  load_cleared => 1,
  fromdate     => $day->clone->add(days => 1),
  todate       => $day->clone->add(days => 6),
});
is_deeply([ map { $_->{reference} } @$loaded ], [ 'load 1' ], 'load_chart_transactions: fromdate and todate');

$loaded = SL::Clearing::load_chart_transactions({ chart_id => $durchlaufende_posten->id, load_cleared => 1, limit => 2 });
is(scalar @$loaded, 2, 'load_chart_transactions: limit');

throws_ok { SL::Clearing::load_chart_transactions({}) } qr/missing chart_id/, 'load_chart_transactions: chart_id is mandatory';

#
# load_chart_transactions with cleared_group_id
#

my $group_bookings = SL::Clearing::load_chart_transactions({ cleared_group_id => $cg_load->id });
is(scalar @$group_bookings, 2, 'load_chart_transactions: cleared_group_id loads all bookings of the group');
is(scalar(grep { $_->{cleared_group_id} == $cg_load->id } @$group_bookings), 2, 'load_chart_transactions: bookings belong to the group');
is(scalar(grep { $_->{cleared} } @$group_bookings), 2, 'load_chart_transactions: group bookings are marked as cleared');
$group_bookings = SL::Clearing::load_chart_transactions({ cleared_group_id => $cg_load->id, chart_id => $bank->id, fromdate => DateTime->new(year => 1990, month => 1, day => 1), todate => DateTime->new(year => 1990, month => 1, day => 2) });
is(scalar @$group_bookings, 2, 'load_chart_transactions: cleared_group_id ignores the other filters');

#
# controller: list
#

clear_up_bookings();

quick_gl($durchlaufende_posten, 100, $bank,                 100, "ctrl 1", $day->clone);
quick_gl($cash,                 100, $durchlaufende_posten, 100, "ctrl 1", $day->clone->add(days => 1));
quick_gl($durchlaufende_posten,  30, $bank,                  30, "ctrl 2", $day->clone->add(days => 2));

my ($controller, $output, $error) = run_action('action_list');
is_deeply(flashes($controller), [ [ 'error', text_of('No chart selected') ] ], 'list: error without a chart');
ok(has_action($controller, 'html', '#clearing_list', ''), 'list: the old list is removed without a chart');

($controller) = run_action('action_list', filter => { chart_id => $cash->id });
is_deeply(flashes($controller), [ [ 'error', text_of('Clearing is not enabled for this chart.') ] ], 'list: error for a chart not enabled for clearing');

# 31 February in the user's date format
my $impossible_date = DateTime->new(year => 2025, month => 2, day => 28)->to_kivitendo =~ s/28/31/r;
($controller, $output, $error) = run_action('action_list', filter => { chart_id => $durchlaufende_posten->id, fromdate => $impossible_date });
ok(!$error, 'list: an impossible date does not die');
is_deeply(flashes($controller), [ [ 'error', text_of('The date #1 is invalid.', $impossible_date) ] ], 'list: error for an impossible date');
ok(has_action($controller, 'html', '#clearing_list', ''), 'list: no bookings for an impossible date');

($controller) = run_action('action_list', filter => { chart_id => $durchlaufende_posten->id, todate => '<b>no date</b>' });
is_deeply(flashes($controller), [ [ 'error', text_of('The date #1 is invalid.', '&lt;b&gt;no date&lt;/b&gt;') ] ], 'list: text that is no date is reported and escaped');

($controller) = run_action('action_list', filter => { chart_id => $durchlaufende_posten->id });
is_deeply(flashes($controller), [], 'list: no flash for a valid filter');
my $ctrl_gl_id = SL::DB::Manager::GLTransaction->find_by(reference => 'ctrl 2')->id;
like(list_html($controller), qr{<a [^>]*href="gl\.pl\?action=edit&amp;id=$ctrl_gl_id"[^>]*>ctrl 2</a>}, 'list: link to the record built by its presenter');
like(list_html($controller), qr{<a [^>]*target="_blank"[^>]*>ctrl 2</a>}, 'list: records open in a new tab');

# invoices and AP transactions are linked by their presenters, too
my $sales_invoice  = create_sales_invoice();
my $ap_transaction = create_ap_transaction();
my $record_link    = sub {
  my ($record_type, $record) = @_;
  my $booking = { record_type => $record_type, trans_id => $record->id, transdate => $day->to_kivitendo, reference => 'x' };
  SL::Controller::Clearing->new->prepare_bookings([ $booking ]);
  return $booking->{record_link};
};
like($record_link->(ar => $sales_invoice),  qr{href="is\.pl\?action=edit&amp;type=invoice&amp;id=@{[ $sales_invoice->id ]}"},  'list: link to a sales invoice');
like($record_link->(ap => $ap_transaction), qr{href="ap\.pl\?action=edit&amp;type=invoice&amp;id=@{[ $ap_transaction->id ]}"}, 'list: link to an AP transaction');
{
  my $instance_data = $::instance_conf->data;
  local $instance_data->{feature_experimental_invoice} = 1;
  like($record_link->(ar => $sales_invoice), qr{href="controller\.pl\?action=Invoice/edit&amp;type=invoice&amp;id=@{[ $sales_invoice->id ]}"}, 'list: link to the new invoice form if it is enabled');
}
is("" . $record_link->(gl => SL::DB::GLTransaction->new(id => 999999999)), 'x', 'list: reference without link if the record does not exist');
clear_up_records();
is(listed_rows($controller), 3, 'list: all uncleared bookings are listed');
ok(has_action($controller, 'run', 'kivi.Clearing.init_list'), 'list: the list is initialized in the browser');

($controller) = run_action('action_list', filter => { chart_id => $durchlaufende_posten->id, fromdate => $day->clone->add(days => 1)->to_kivitendo });
is(listed_rows($controller), 2, 'list: fromdate');

($controller) = run_action('action_list', setup => sub { $_[0]->limit(2) }, filter => { chart_id => $durchlaufende_posten->id });
is(listed_rows($controller), 2, 'list: no more bookings than the limit');
is_deeply(flashes($controller), [ [ 'warning', text_of('Only the first #1 bookings are shown. Please narrow down the filter.', 2) ] ], 'list: warning if the limit is exceeded');

#
# controller: create_cleared_group
#

my @ctrl_1 = acc_trans_ids_for($durchlaufende_posten, "ctrl 1");
my @ctrl_2 = acc_trans_ids_for($durchlaufende_posten, "ctrl 2");

($controller) = run_action('action_create_cleared_group', acc_trans_ids => [ @ctrl_1, @ctrl_2 ]);
is_deeply(flashes($controller), [ [ 'error', text_of('The amounts of the selected bookings do not add up to 0. Please reload the list.') ] ], 'create: the reason is shown if the sum is not 0');
is(SL::DB::Manager::ClearedGroup->get_all_count, 0, 'create: no cleared group if the sum is not 0');

($controller) = run_action('action_create_cleared_group', acc_trans_ids => [ 'abc', $ctrl_1[0] ]);
is_deeply(flashes($controller), [ [ 'error', text_of('Please select at least two bookings.') ] ], 'create: invalid ids are ignored, a single booking is not cleared');

($controller) = run_action('action_create_cleared_group', acc_trans_ids => \@ctrl_1);
my $ctrl_group = SL::DB::Manager::ClearedGroup->get_first;
ok($ctrl_group, 'create: cleared group created');
is_deeply(flashes($controller), [ [ 'info', text_of('Cleared bookings') ] ], 'create: success message');
my ($mark_cleared) = grep { $_->[0] eq 'run' && $_->[1] eq 'kivi.Clearing.mark_cleared' } @{ $controller->js->to_array };
is_deeply($mark_cleared, [ 'run', 'kivi.Clearing.mark_cleared', $ctrl_group->id, \@ctrl_1 ], 'create: bookings are marked as cleared in the browser');

($controller) = run_action('action_list', filter => { chart_id => $durchlaufende_posten->id });
is(listed_rows($controller), 1, 'list: cleared bookings are hidden');
($controller) = run_action('action_list', filter => { chart_id => $durchlaufende_posten->id, load_cleared => 1 });
is(listed_rows($controller), 3, 'list: load_cleared also lists cleared bookings');

#
# controller: show_cleared_group and remove_cleared_group
#

($controller, $output) = run_action('action_show_cleared_group', cleared_group_id => $ctrl_group->id);
like($output, qr/ctrl 1/, 'show: the bookings of the group are shown');

(undef, undef, $error) = run_action('action_show_cleared_group', cleared_group_id => 999999999);
like($error, qr/\Q${\ t8('The cleared group does not exist anymore.') }\E/, 'show: error for a group that does not exist');

$durchlaufende_posten->clearing(0);
$durchlaufende_posten->save(changes_only => 1);
(undef, undef, $error) = run_action('action_remove_cleared_group', cleared_group_id => $ctrl_group->id);
like($error, qr/invalid cleared group/, 'remove: not possible after clearing was disabled for the chart');
is(SL::DB::Manager::ClearedGroup->get_all_count(where => [ id => $ctrl_group->id ]), 1, 'remove: the group is kept after clearing was disabled for the chart');
$durchlaufende_posten->clearing(1);
$durchlaufende_posten->save(changes_only => 1);

($controller) = run_action('action_remove_cleared_group', cleared_group_id => $ctrl_group->id);
is(SL::DB::Manager::ClearedGroup->get_all_count(where => [ id => $ctrl_group->id ]), 0, 'remove: the group is deleted');
is_deeply(flashes($controller), [ [ 'info', text_of('Removed cleared group') ] ], 'remove: success message');
ok(has_action($controller, 'run', 'kivi.Clearing.mark_uncleared', $ctrl_group->id), 'remove: bookings are marked as uncleared in the browser');

#
# controller: form
#

($controller, $output) = run_action('action_form', filter => { chart_id => $cash->id });
like($output, qr/\Q${\ $cash->accno }\E/,                       'form: hint names the chart not enabled for clearing');
like($output, qr/am\.pl\?[^"]*\baction=edit_account\b/,           'form: hint links to the chart');

# the list is loaded on page load by this script, the form's onsubmit calls the same function
my $auto_load = qr/\$\(function\(\) \{ kivi\.Clearing\.load_list\(\); \}\);/;

($controller, $output, $error) = run_action('action_form', filter => { chart_id => $durchlaufende_posten->id, fromdate => $impossible_date });
ok(!$error, 'form: an impossible date does not die');
is_deeply([ map { [ $_->[0], "$_->[1]" ] } SL::Helper::Flash->flash_contents ], [ [ 'error', text_of('The date #1 is invalid.', $impossible_date) ] ], 'form: error for an impossible date');
unlike($output, $auto_load, 'form: the list is not loaded automatically with an impossible date');

($controller, $output) = run_action('action_form', filter => { chart_id => $durchlaufende_posten->id });
like($output, $auto_load, 'form: the list is loaded automatically if a chart is given');

done_testing;
clear_up();

1;

# Calls a controller action like a request would, with a fresh $::form.
# Returns the controller, the output and the error if the action died.
sub run_action {
  my ($action, %params) = @_;

  my $setup = delete $params{setup};
  $::form   = Support::TestSetup->create_new_form;
  $::form->{$_} = $params{$_} for keys %params;

  my $controller = SL::Controller::Clearing->new;
  $setup->($controller) if $setup;

  my $output = '';
  open(my $fh, '>', \$output) or die;
  binmode $fh, ':utf8';
  my $old_fh = select $fh;
  my $ok     = eval { $controller->$action; 1 };
  my $error  = $ok ? undef : $@;
  select $old_fh;
  close $fh;

  return ($controller, $output, $error);
}

# flash messages sent to the browser as [ type, message ]
sub flashes {
  my ($controller) = @_;
  return [ map { [ $_->[1], "$_->[2]" ] } grep { $_->[0] eq 'flash' } @{ $controller->js->to_array } ];
}

sub has_action {
  my ($controller, @wanted) = @_;
  foreach my $action (@{ $controller->js->to_array }) {
    my @strings = map { !defined($_) ? '' : ref($_) ? $_ : "$_" } @$action[0 .. $#wanted];
    return 1 if join("\0", @strings) eq join("\0", @wanted);
  }
  return 0;
}

sub list_html {
  my ($controller) = @_;
  my ($html) = map { $_->[2] } grep { $_->[0] eq 'html' && $_->[1] eq '#clearing_list' } @{ $controller->js->to_array };
  return $html // '';
}

sub listed_rows {
  my ($controller) = @_;
  return scalar(() = list_html($controller) =~ m/<tr class="listrow"/g);
}

# errors the user can do something about are thrown as SL::X::FormError
# with a translated message
sub clearing_fails_ok {
  my ($code, $message, $name) = @_;

  my $error = do { local $@; eval { $code->(); 1 } ? undef : $@ };
  ok(ref($error) && $error->isa('SL::X::FormError') && ($error->error eq text_of($message)), $name)
    or diag('error: ' . ($error // 'none'));
}

sub clear_up_bookings {
  "SL::DB::Manager::${_}"->delete_all(all => 1) for qw( ClearedGroup AccTransaction GLTransaction);
}

sub clear_up_records {
  "SL::DB::Manager::${_}"->delete_all(all => 1) for qw(InvoiceItem Invoice PurchaseInvoice Part Customer Vendor);
}

sub clear_up {
  clear_up_bookings();
  clear_up_records();
  foreach my $chart (@clearing_charts) {
    next unless defined $orig_clearing{$chart->id};
    $chart->clearing($orig_clearing{$chart->id});
    $chart->save(changes_only => 1);
  }
}

sub acc_trans_ids_for {
  my ($chart, $reference) = @_;

  my $query = 'select acc_trans_id from acc_trans where chart_id = ? and trans_id in (select id from gl where reference = ?) order by acc_trans_id';
  return selectall_array_query($::form, $dbh, $query, $chart->id, $reference);
}

sub quick_gl {
  my ($chart_credit, $amount_credit, $chart_debit, $amount_debit, $reference, $transdate) = @_;

  my $gl_transaction = SL::DB::GLTransaction->new(
    taxincluded => 1,
    reference   => $reference,
    description => '1',
    transdate   => $transdate // get_random_date(),
  )->add_chart_booking(
    chart  => $chart_credit,
    credit => $amount_credit,
    tax_id => $tax_0->id,
  )->add_chart_booking(
    chart  => $chart_debit,
    debit  => $amount_debit,
    tax_id => $tax_0->id,
  )->post;
}

sub create_cleared_for_chart_and_reference {
  my ($chart, $reference) = @_;

  my @acc_trans_ids = acc_trans_ids_for($chart, $reference);
  my $cg = SL::Clearing::create_cleared_group(\@acc_trans_ids);
  ($cg, scalar @acc_trans_ids);  # return cleared_group and expected number of acc_trans_ids (for testing)
}

sub get_random_date {
  my ($max_subtract_days, $max_add_days) = @_;

  $max_subtract_days //= 30;
  $max_add_days      //=  0;

  my $span = $max_subtract_days + $max_add_days;
  my $rand = int(rand($span));

  return DateTime->today_local->subtract( days => $max_subtract_days )->add( days => $rand );
}

# translated text as a plain string, for comparisons
sub text_of {
  return '' . t8(@_);
}
