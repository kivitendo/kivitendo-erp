# -*- Mode: perl; indent-tabs-mode: nil -*-
#
# Tests for search profiles (SL::SearchProfileManager) in the transaction
# report searches: ar.pl (ar/search) and ap.pl (ap/search), including the
# l_attachments/l_documents column switches.

use strict;
use Test::More;

use lib 't';
use utf8;

use CGI;
use Template;

use Support::TestSetup;
use Support::Integration qw(make_request);

use SL::Form;
use SL::Layout::Classic;
use SL::Request;
use SL::SearchProfileManager;

Support::TestSetup::login();
Support::Integration::setup();

# reports/searches need a layout with an action bar
$::request = SL::Request->new(cgi => CGI->new({}), layout => SL::Layout::Classic->new);
$::request->presenter->{template} = Template->new(Support::TestSetup->template_config());

# set locale to en so we can match texts
local $::locale = Locale->new('en');

sub roundtrip {
  my ($manager, $module, $name) = @_;

  is($manager->module, $module, "$module: manager module");

  my %form = (
    l_documents   => 'Y',
    l_attachments => 'Y',
    l_items       => 'Y',
    invnumber     => 'RE-TEST-1',
    open          => 1,
  );
  my $profile = $manager->save_profile(form => \%form, name => $name, default_profile => 0);
  ok($profile && $profile->id, "$module: profile saved (id " . ($profile ? $profile->id : '?') . ")");
  is($profile->module, $module, "$module: saved with correct module");

  my %form2 = ();
  $manager->load_profile(profile => $profile, form => \%form2);
  is($form2{l_documents},   1,         "$module: l_documents stored and loaded");
  is($form2{l_attachments}, 1,         "$module: l_attachments stored and loaded");
  is($form2{l_items},       1,         "$module: l_items stored and loaded");
  is($form2{invnumber},     'RE-TEST-1', "$module: text field stored and loaded");
  is($form2{open},          1,         "$module: boolean stored and loaded");
  is($form2{l_name},        1,         "$module: default (l_name) applied on load");

  $manager->delete_profile(profile_id => $profile->id);
  is(SL::DB::Manager::SearchProfile->get_all_count(where => [ id => $profile->id ]), 0,
     "$module: profile deleted");
}

# ar.pl first (its setup_search_profile_manager lands in main::)
require "bin/mozilla/ar.pl";
roundtrip(main::setup_search_profile_manager(), 'ar/search', 'TEST-PROFILE-ar');

# then ap.pl: re-require to get its subs into main::
delete $INC{"bin/mozilla/ar.pl"};
require "bin/mozilla/ap.pl";
roundtrip(main::setup_search_profile_manager(), 'ap/search', 'TEST-PROFILE-ap');

note('ar search form binds values to the template (profile prefill)');
{
  # l_attachments/l_documents checkboxes are only rendered with doc_storage enabled
  $::instance_conf->data;
  local $::instance_conf->{data}{doc_storage} = 1;
  require "bin/mozilla/ar.pl" if !exists $INC{"bin/mozilla/ar.pl"};
  my ($out, $err) = eval { make_request('ar', 'search',
    l_documents => 'Y', l_tax => 'Y', invnumber => 'RE-PREFILL', open => 'Y') };
  ok(!$@, 'ar search renders' . ($@ ? ": $@" : ''));
  like($out, qr/name="l_documents"[^>]*checked|checked[^>]*name="l_documents"/, 'l_documents checkbox is checked from form value');
  like($out, qr/name="invnumber"[^>]*value="RE-PREFILL"|value="RE-PREFILL"[^>]*name="invnumber"/, 'invnumber input is prefilled from form value');
  like($out, qr/name="open"[^>]*checked|checked[^>]*name="open"/, 'open checkbox is checked from form value');
  unlike($out, qr/name="l_taxzone"[^>]*checked/, 'unset l_taxzone checkbox is not checked');
}

done_testing();
