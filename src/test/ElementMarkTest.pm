# uaRO's element mark of a monster (7B03): what the bot remembers and how target_elementMark reads it
package ElementMarkTest;
use strict;

use Test::More;
use Globals;
use Misc;
use Skill;
use AI;
use Commands;
use ActorList;
use Actor::Monster;
use FileParsers;
use Network::Receive::ServerType8;

sub start {
	print "### Starting ElementMarkTest\n";
	AI::clear();
	$monstersList = new ActorList('Actor::Monster');
	my $id = pack('V', 110000123);
	my $monster = new Actor::Monster;
	$monster->{ID} = $id;
	$monster->{name} = 'Hydra';
	$monstersList->add($monster);

	my $parser = new Network::Receive::ServerType8;
	my $mark = sub { $parser->parse(pack("v a4 C", 0x7B03, $_[1] || $id, $_[0]), $parser) };
	my $is = sub { local $config{slot_target_elementMark} = $_[0]; checkMonsterCondition('slot_target', $monster) ? 1 : 0 };

	my %lengths;
	parseDataFile_lc('../../tables/recvpackets.txt', \%lengths);
	is($lengths{'7b03'}, 7, '7B03 is 7 bytes');
	is($parser->{packet_list}{'7B03'}[0], 'monster_element_mark', '7B03 has a handler');

	is_deeply([map { $is->($_) } 'none', 'any', 'Wind'], [1, 0, 0], 'no mark');
	$mark->(4);
	is($monster->{elementMark}, 'Wind', 'marked');
	is_deeply([map { $is->($_) } 'none', 'any', 'Wind', 'fire, wind', 'Fire'], [0, 1, 1, 1, 0], 'marked, weakest to Wind');
	$mark->(7);
	is_deeply([map { $is->($_) } 'Shadow', 'Wind'], [1, 0], 'its element changed');
	$mark->(0);
	ok(!exists $monster->{elementMark}, 'used up');
	is($is->('none'), 1, 'none again');
	$mark->(3, pack('V', 5));
	ok(!defined $monstersList->getByID(pack('V', 5)), 'a monster we do not see is left alone');
	$mark->(200);
	ok(!exists $monster->{elementMark}, 'an unknown element is no mark');
	undef $monstersList;
}

1;
