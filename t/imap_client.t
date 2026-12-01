# -*- Mode: perl; indent-tabs-mode: nil -*-
#
# Tests for SL::IMAPClient::_parse_date (Date header parsing of emails),
# used by the ImportRecordEmails background job.

use strict;
use Test::More;

use lib 't';
use utf8;

use SL::IMAPClient;

# RFC 2822 Date header with GMT zone name (previously failed: %z does not
# accept named zones)
is(SL::IMAPClient::_parse_date('Sat, 14 Nov 2026 04:50:42 GMT'),
   '2026-11-14 04:50:42', 'RFC 2822 date with GMT zone');

# other named zones
is(SL::IMAPClient::_parse_date('Sat, 14 Nov 2026 04:50:42 UTC'),
   '2026-11-14 04:50:42', 'UTC zone name');
is(SL::IMAPClient::_parse_date('Sat, 14 Nov 2026 04:50:42 +0100'),
   '2026-11-14 03:50:42', 'numeric offset +0100 is converted to UTC');
is(SL::IMAPClient::_parse_date('Sat, 14 Nov 2026 04:50:42 EST'),
   '2026-11-14 09:50:42', 'obsolete zone name EST (-0500)');

# without seconds
is(SL::IMAPClient::_parse_date('Sat, 14 Nov 2026 04:50 GMT'),
   '2026-11-14 04:50:00', 'missing seconds are added');

# without day name
is(SL::IMAPClient::_parse_date('14 Nov 2026 04:50:42 +0000'),
   '2026-11-14 04:50:42', 'no day name');

# messy whitespace
is(SL::IMAPClient::_parse_date("  Sat,   14  Nov 2026   04:50:42   GMT  \n"),
   '2026-11-14 04:50:42', 'extra whitespace');

# empty/undef header
is(SL::IMAPClient::_parse_date(''),  '', 'empty date');
is(SL::IMAPClient::_parse_date(undef), '', 'undef date');

# months that differ between english and german
is(SL::IMAPClient::_parse_date('Tue, 15 Dec 2026 10:00:00 GMT'),
   '2026-12-15 10:00:00', 'December (Dec vs Dez)');
is(SL::IMAPClient::_parse_date('Fri, 15 May 2026 10:00:00 GMT'),
   '2026-05-15 10:00:00', 'May (May vs Mai)');

done_testing();
