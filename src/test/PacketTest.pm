# What we read from and send to our server (uAthena, packet_ver 22)
package PacketTest;

use strict;
use Test::More;
use Globals;
use Misc;
use Network;
use Network::Receive::ServerType8;
use Network::Send::ServerType8;
use FileParsers;
use Actor::You;
use Actor::Item;
use InventoryList::Storage;

{
	package PacketTest::Net;
	sub new { bless { sent => [], state => $_[1] } }
	sub serverAlive { 1 }
	sub clientAlive { 0 }
	sub version { 0 }
	sub getState { $_[0]{state} }
	sub setState { $_[0]{state} = $_[1] }
	sub serverSend { push @{$_[0]{sent}}, $_[1] }
}

sub start {
	note('Starting ' . __PACKAGE__);
	# not "local": the modules would go on seeing the old variables
	my @old = ($masterServer, $char, $net, $accountID, $questList, {%rpackets});
	$masterServer = {serverType => 8};
	$net = PacketTest::Net->new(Network::IN_GAME);
	$questList = {};
	FileParsers::parseRecvpackets('../../tables/recvpackets.txt', \%rpackets);
	$accountID = pack('V', 2000001);
	$char = Actor::You->new;
	my $in = Network::Receive::ServerType8->new;
	my $out = Network::Send::ServerType8->new;
	$out->{net} = $net;
	my $read = sub { $in->parse($_[0], $in) };

	# a stat the server refused to raise keeps its value
	$char->{str} = 40;
	$read->(pack('v2 C2', 0x00BC, 13, 0, 0));
	is($char->{str}, 40, 'refused stat');
	$read->(pack('v2 C2', 0x00BC, 13, 1, 41));
	is($char->{str}, 41, 'raised stat');

	# every objective of a quest, not only the first one
	$read->(pack('v3 V2 v2 V2 v2', 0x02B5, 30, 2, 7, 1002, 10, 3, 7, 1113, 20, 5));
	is($questList->{7}{missions}{1002}{count}, 3, 'first objective');
	is($questList->{7}{missions}{1113}{count}, 5, 'second objective');

	# a new character: 108 bytes, like in the list of characters
	is($rpackets{'006D'}{length}, 110, 'length of 006D');
	my @t = @{$in->{packet_list}{'006D'}};
	is(length(pack($t[1], ('') x @{$t[2]})), 108, 'fields of 006D');

	# a failed use takes nothing away
	is($in->{packet_list}{'00A8'}[2][2], 'success', '00A8 has the result');

	# only what the server knows is sent
	$net->{sent} = [];
	$out->sendMove(100, 120);
	is(scalar(@{$net->{sent}}), 1, 'known packet');
	$out->sendCashShopOpen();
	is(scalar(@{$net->{sent}}), 1, 'unknown packet');
	$out->sendGetCharacterName(pack('V', 150001));
	is(unpack('H*', $net->{sent}[1]), 'a200' . '00' x 9 . unpack('H*', pack('V', 150001)), 'solvecharname');
	$net->{state} = Network::CONNECTED_TO_CHAR_SERVER();
	$out->sendCharLogin(0);
	is(scalar(@{$net->{sent}}), 3, 'char-server packet');

	# storage: when to look for an item again
	my $s = InventoryList::Storage->new;
	ok(!$s->lacks('Jellopy'), 'never opened');
	$s->open({items => 0, items_max => 10});
	ok($s->lacks('Jellopy'), 'open and not there');
	$s->close;
	ok($s->lacks('Jellopy'), 'not there a moment ago');
	$s->{openedAt} -= 1801;
	ok(!$s->lacks('Jellopy'), 'long ago: look again');

	# the list the server sends replaces what was remembered
	my $put = sub { my $i = Actor::Item->new; @{$i}{qw(index nameID name amount)} = @_; $s->add($i) };
	$s->beginList; $put->(1, 909, 'Jellopy', 20); $put->(2, 949, 'Feather', 7);
	$s->open({items => 2, items_max => 10}); $s->close;
	$s->beginList; $put->(1, 949, 'Feather', 7); $s->beginList;
	$s->open({items => 1, items_max => 10});
	is($s->size, 1, 'nothing old is left');
	is($s->getByServerIndex(1)->{name}, 'Feather', 'the index is of the new list');
	$s->close; $s->open({items => 0, items_max => 10});
	is($s->size, 0, 'emptied storage');

	# who opened it, and closing it until the server answers
	$s->close; $s->open({items => 1, items_max => 10});
	ok(!$s->openedByAI, 'opened by the player');
	$s->close; $s->requestedByAI; $s->open({items => 1, items_max => 10});
	ok($s->openedByAI, 'opened by storageAuto');
	is($s->closeTry, 1, 'first attempt to close');
	is($s->closeTry, 0, 'the server has time to answer');
	$s->{closeTime} -= 2;
	is($s->closeTry, 2, 'no answer: again');
	$s->close;
	ok(!$s->openedByAI, 'closed');

	($masterServer, $char, $net, $accountID, $questList) = @old;
	%rpackets = %{$old[5]};
}

1;
