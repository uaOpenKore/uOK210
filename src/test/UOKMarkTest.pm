# A unit test for Network::UOKMark (the uaRO map login mark).
package UOKMarkTest;

use strict;
use Test::More;
use Network::UOKMark;

sub start {
	print "### Starting UOKMarkTest\n";

	is(Network::UOKMark::langIndex('en'), 1, "en is 1");
	is(Network::UOKMark::langIndex('uk_UA.UTF-8'), 2, "uk_UA.UTF-8 is uk (2)");
	is(Network::UOKMark::langIndex('ru'), 3, "ru is 3");
	is(Network::UOKMark::langIndex('ru_RU'), 3, "ru_RU is 3");
	is(Network::UOKMark::langIndex('de_DE.utf8'), 7, "de_DE.utf8 is 7");
	is(Network::UOKMark::langIndex('pt_BR'), 22, "pt_BR is pt (22)");
	is(Network::UOKMark::langIndex('zh_CN'), 30, "zh_CN is zh (30)");
	is(Network::UOKMark::langIndex('zh_TW.Big5'), 31, "zh_TW is 31");
	is(Network::UOKMark::langIndex('zh_HK'), 31, "zh_HK is traditional (31)");
	is(Network::UOKMark::langIndex('no_NO'), 19, "no is nb (19)");
	is(Network::UOKMark::langIndex('C'), 0, "C is unknown (0)");
	is(Network::UOKMark::langIndex(''), 0, "empty is unknown (0)");
	is(Network::UOKMark::langIndex(undef), 0, "undef is unknown (0)");
	is(Network::UOKMark::langIndex('be_BY'), 32, "be is 32");
	is(Network::UOKMark::langIndex('fil'), 36, "fil is 36");
	is(Network::UOKMark::langIndex('tl_PH'), 36, "tl (the file code of Filipino) is fil (36)");
	is(Network::UOKMark::langIndex('hr'), 39, "hr is 39");
	is(Network::UOKMark::langIndex('fa_IR'), 40, "fa is 40");
	is(Network::UOKMark::langIndex('eo'), 0, "a language not in the list is 0");

	my ($rev, $lang, $mark) = Network::UOKMark::mapLoginFields('ru_RU.UTF-8');
	is($rev, pack('v', Network::UOKMark::REVISION), "bytes 2-3: the revision");
	is($lang, pack('C', 3), "byte 8: the language index");
	is($mark, "UOK" . pack('C', 3), "bytes 13-16: UOK + capabilities: Renewal NPCs (bit 0), language (bit 1)");

	($rev, $lang, $mark) = Network::UOKMark::mapLoginFields('C');
	is($lang, pack('C', 0x65), "unknown language: byte 8 keeps the original padding");
	is($mark, "UOK" . pack('C', 1), "unknown language: only the Renewal NPCs bit");
}

1;
