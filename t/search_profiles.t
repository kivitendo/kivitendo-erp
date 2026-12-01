# -*- Mode: perl; indent-tabs-mode: nil -*-
#
# Tests for search profiles (SL::SearchProfileManager) in the transaction
# report searches: ar.pl (ar/search) and ap.pl (ap/search), including the
# l_attachments/l_documents column switches.

use strict;
use Test::More;

use lib 't';
use utf8;

use Support::TestSetup;

use SL::SearchProfileManager;

Support::TestSetup::login();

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

done_testing();
