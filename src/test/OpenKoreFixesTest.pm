# Regression tests for the fixes taken from upstream OpenKore (2017 - 2026)
package OpenKoreFixesTest;
use strict;

use Test::More;
use File::Temp qw(tempdir);
use Globals;
use Utils;
use Utils::Benchmark;
use Misc;
use Skill;
use AI;
use AI::CoreLogic;
use Actor::You;
use Actor::Item;
use Actor::Player;
use Commands;
use FileParsers;
use Network;
use Network::Receive;
use Network::Receive::ServerType0;

{
	# Remembers every packet the code wants to send
	package OpenKoreFixesTest::Sender;
	our @calls;
	our $AUTOLOAD;
	sub AUTOLOAD {
		my ($self, @args) = @_;
		(my $name = $AUTOLOAD) =~ s/.*:://;
		return if $name eq 'DESTROY';
		push @calls, [$name, @args];
		return;
	}
	package OpenKoreFixesTest::Net;
	sub getState { Network::IN_GAME }
	sub clientAlive { 0 }
}

sub sent { my ($name) = @_; return grep { $_->[0] eq $name } @OpenKoreFixesTest::Sender::calls }
sub forget { @OpenKoreFixesTest::Sender::calls = () }

sub item {
	my ($name, $index, %extra) = @_;
	my $item = Actor::Item->new;
	$item->{$_} = $extra{$_} for keys %extra;
	$item->{name} = $name;
	$item->{index} = $index;
	$item->{ID} = $index;
	$item->{nameID} ||= 500 + $index;
	$item->{amount} = 1 if !defined $item->{amount};
	$char->inventory->add($item);
	return $item;
}

sub fresh {
	$char = new Actor::You;
	$char->{ID} = $accountID = pack('V', 2000001);
	$char->{equipment} = {};
	$char->inventory->{state} = 0;
	AI::clear();
	forget();
}

sub start {
	subtest 'Fixes from OpenKore' => sub {
		no warnings 'redefine';
		# "local" on an imported variable would only be seen in this package
		my @saved = ($messageSender, $net, $field, {%config}, {%timeout});
		$messageSender = bless {}, 'OpenKoreFixesTest::Sender';
		$net = bless {}, 'OpenKoreFixesTest::Net';
		local *InventoryList::Inventory::isReady = sub { 1 };

		subtest $_->[0] => $_->[1] for (
			['several stacks', \&stacks], ['equipment', \&equipment], ['drop', \&dropping],
			['shop.txt', \&shop], ['auto teleport', \&teleport], ['target HP', \&targetHP],
			['pet', \&pet], ['movement direction', \&direction], ['storage zeny', \&storageZeny],
			['follow', \&follow], ['guild', \&guild], ['friends', \&friends], ['messages', \&messages],
			['deal', \&deal], ['GM names', \&gmNames], ['timeouts.txt', \&timeouts],
			['parseArgs', \&arguments], ['arrow crafting', \&arrows],
			['nobody near', \&nobodyNear], ['equipAuto by weight', \&equipByWeight],
		);
		AI::clear();
		($messageSender, $net, $field) = @saved;
		%config = %{$saved[3]};
		%timeout = %{$saved[4]};
		undef $char;
		undef @$_ for \(@friendsID, @privMsgUsers, @arrowCraftID, @skillsID);
		undef %$_ for \(%friends, %pet, %incomingGuild, %arrowcraft_items);
	};
}

sub stacks {
	fresh();
	item('Red Potion', 2, amount => 10);
	item('Red Potion', 3, amount => 40);
	is($char->inventory->sumByName('red potion'), 50, 'the name is not case sensitive');
	$config{testSelf_inInventory} = 'Red Potion > 30';
	ok(checkSelfCondition('testSelf'), 'all the stacks are counted');
	$config{testSelf_inInventory} = 'Red Potion < 30';
	ok(!checkSelfCondition('testSelf'), '... for "less than" too');
	delete $config{testSelf_inInventory};
}

sub equipment {
	fresh();
	my @rings = (item('Ring', 2), item('Ring', 3));
	Actor::Item::bulkEquip({ rightAccessory => 'Ring', leftAccessory => 'Ring' });
	is_deeply([sort map { $_->[1] } sent('sendEquip')], [2, 3], 'two equal accessories: both are put on');

	fresh();
	@rings = (item('Ring', 2, equipped => 8, type_equip => 136), item('Ring', 3, equipped => 128, type_equip => 136));
	$char->{equipment} = { rightAccessory => $rings[0], leftAccessory => $rings[1] };
	Commands::cmdUnequip('uneq', 'leftAccessory Ring');
	is_deeply([map { $_->[1] } sent('sendUnequip')], [3], 'uneq <slot> <name> takes off the item of that slot');

	my $receive = bless {}, 'Network::Receive::ServerType0';
	local *Network::Receive::ServerType0::changeToInGameState = sub { 1 };
	$receive->unequip_item({ switch => '00AC', index => 3, type => 0, success => 0 });
	ok($rings[1]{equipped}, 'refused by the server: still equipped');
	$receive->unequip_item({ switch => '00AC', index => 3, type => 128, success => 1 });
	ok(!$rings[1]{equipped}, 'taken off');
}

sub dropping {
	fresh();
	my @items = map { item("Item $_", $_ + 2) } 0 .. 3;
	my @dropped;
	local *AI::ai_drop = sub { push @dropped, [@_] };
	local *main::ai_drop = \&AI::ai_drop;
	Commands::cmdDrop('drop', '1 abc');
	is(scalar @dropped, 0, 'a wrong amount drops nothing');
	Commands::cmdDrop('drop', '0,2-3 5');
	is_deeply(\@dropped, [[[0, 2, 3], 5]], 'list and amount');
}

sub shop {
	my $file = tempdir(CLEANUP => 1) . '/shop.txt';
	my $parse = sub {
		open my $f, '>', $file or die;
		print $f "Title\nApple\t$_[0]\t5\n";
		close $f;
		my %shop;
		return (parseShopControl($file, \%shop), \%shop);
	};
	my ($ok, $shop) = $parse->('1,000..2,000');
	ok($ok, 'range');
	is($shop->{items}[0]{price}, 1000);
	is($shop->{items}[0]{priceMax}, 2000);
	ok(($parse->('1000'))[0], 'one price');
	ok(!($parse->('2,000..1,000'))[0], 'maximum below minimum');
	ok(!($parse->('1000..abc'))[0], 'maximum is not a number');
	ok(!($parse->('1000.2000'))[0], 'one dot');
}

sub teleport {
	fresh();
	my $calls = 0;
	$field = bless {}, 'OpenKoreFixesTest::Field';
	local *OpenKoreFixesTest::Field::isCity = sub { 0 };
	local *OpenKoreFixesTest::Field::baseName = sub { 'prt_fild01' };
	local *AI::CoreLogic::useTeleport = sub { $calls++; 1 };
	local *AI::SlaveManager::isIdle = sub { 1 };
	@playersID = @monstersID = ();
	$config{teleportAuto_idle} = 1;
	$timeout{ai_teleport_idle} = { time => 1, timeout => 1 };
	$char->{dead} = 1;
	AI::CoreLogic::processAutoTeleport();
	is($calls, 0, 'not while dead');
	$char->{dead} = 0;
	AI::CoreLogic::processAutoTeleport();
	is($calls, 1, 'alive');
	delete $config{teleportAuto_idle};
}

sub targetHP {
	fresh();
	my $player = Actor::Player->new;
	$player->{ID} = pack('V', 2000002);
	local *Actor::get = sub { $player };
	$config{testTarget_hp} = '< 50%';
	ok(!checkPlayerCondition('testTarget', $player->{ID}), 'HP of a stranger is not known');
	@$player{qw(hp hp_max)} = (30, 100);
	ok(checkPlayerCondition('testTarget', $player->{ID}), 'low HP');
	$player->{hp} = 90;
	ok(!checkPlayerCondition('testTarget', $player->{ID}), 'enough HP');
	delete $config{testTarget_hp};
}

sub pet {
	fresh();
	%pet = (hungry => 0, name => 'Poring');
	@config{qw(pet_autoFeed pet_hunger pet_return)} = (1, 25, -1);
	$timeout{ai_petFeed} = { time => 1, timeout => 1 };
	AI::CoreLogic::processFeed();
	is_deeply([sent('sendPetMenu')], [['sendPetMenu', 1]], 'fed at hunger 0');
	forget();
	%pet = ();
	$timeout{ai_petFeed}{time} = 1;
	AI::CoreLogic::processFeed();
	is(scalar(sent('sendPetMenu')), 0, 'no pet');
}

sub direction {
	# almost straight up, a little to either side of 0/360 degrees
	for ([1, 100, -1, 100], [-1, 100, 1, 100]) {
		my ($x, $y, $tx, $ty) = @$_;
		for my $turn ([1, 0], [0, 1]) {
			my ($a, $b) = $turn->[0] ? ([$x, $y], [$tx, $ty]) : ([$y, $x], [$ty, $tx]);
			ok(checkMovementDirection({ x => 0, y => 0 }, { x => $a->[0], y => $a->[1] },
				{ x => $b->[0], y => $b->[1] }, 15), "(@$a) towards (@$b)");
		}
	}
	ok(!checkMovementDirection({ x => 0, y => 0 }, { x => 1, y => 0 }, { x => -100, y => 0 }, 15), 'the other way');
}

sub storageZeny {
	fresh();
	$char->{jobID} = 7;
	$config{minStorageZeny} = 50;
	delete $config{storageAuto_useChatCommand};
	$char->{zeny} = 10;
	ok(!ai_canOpenStorage(), 'not enough zeny');
	$char->{zeny} = 50;
	ok(ai_canOpenStorage(), 'enough');

	$config{storageAuto} = 1;
	$char->{zeny} = 10;
	AI::queue('buyAuto', { done => 1 });
	AI::CoreLogic::processAutoBuy();
	ok(!AI::inQueue('storageAuto'), 'after buying: no walk to a storage that cannot be opened');
	delete @config{qw(storageAuto minStorageZeny)};
}

sub follow {
	fresh();
	AI::queue('follow', {});
	AI::queue('route', {});
	AI::CoreLogic::dropFollowRoute();
	is_deeply(\@ai_seq, ['follow'], 'the old route is dropped');
	AI::queue('storageAuto', {});
	AI::queue('route', {});
	AI::CoreLogic::dropFollowRoute();
	is_deeply(\@ai_seq, ['route', 'storageAuto', 'follow'], 'the route of another task is kept');
}

sub guild {
	fresh();
	%incomingGuild = (ID => 'abcd', Type => 2);
	Commands::cmdGuild('guild', 'join 1');
	is_deeply([sent('sendGuildAlly')], [['sendGuildAlly', 'abcd', 1]], 'alliance');
	is(scalar(sent('sendGuildJoin')), 0);
	%incomingGuild = (ID => 'abcd', Type => 1);
	Commands::cmdGuild('guild', 'join 1');
	is_deeply([sent('sendGuildJoin')], [['sendGuildJoin', 'abcd', 1]], 'join');
}

sub friends {
	fresh();
	@friendsID = (0, 1, 2);
	%friends = map { $_ => { name => "F$_", accountID => "aaa$_", charID => "ccc$_" } } 0 .. 2;
	my $receive = bless {}, 'Network::Receive::ServerType0';
	$receive->friend_removed({ friendAccountID => 'aaa1', friendCharID => 'ccc1' });
	Commands::cmdFriend('friend', 'remove 2');
	is(scalar(sent('sendFriendRemove')), 0, 'a removed friend');
	Commands::cmdFriend('friend', 'remove 3');
	is_deeply([sent('sendFriendRemove')], [['sendFriendRemove', 'aaa2', 'ccc2']], 'the next one');
	$receive->friend_response({ type => 0, name => "New", RAW_MSG => "\0\0\0\0AAAACCCC" });
	is($friends{1}{name}, 'New', 'the free place is used');
	is($friends{2}{name}, 'F2', 'the others are kept');
	is($friendsID[1], 1);
}

sub messages {
	fresh();
	delete $config{message_length_max};
	my $text = join '', map { chr(ord('a') + $_ % 26) } 0 .. 199;
	for my $before ('', 'hello ') {
		forget();
		sendMessage($messageSender, 'c', $before . $text);
		my $all = join '', map { $_->[1] } sent('sendChat');
		(my $expected = $before . $text) =~ s/ //g;
		$all =~ s/ //g;
		is($all, $expected, "a long word is complete after '$before'");
		is(scalar(grep { length $_->[1] > 80 } sent('sendChat')), 0, 'no line is too long');
	}

	forget();
	@privMsgUsers = ('First');
	Commands::cmdPrivateMessage('pm', '1 hi');
	Commands::cmdPrivateMessage('pm', '"12345" hi');
	is_deeply([map { $_->[1] } sent('sendPrivateMsg')], ['First', '12345'], 'number and a name of digits');
	ok(!Misc->can('validate'), 'no hidden limit of private messages');
}

sub deal {
	fresh();
	my $receive = bless {}, 'Network::Receive::ServerType0';
	for my $type (0, 1, 2, 4, 5) {
		%incomingDeal = (name => 'A');
		%outgoingDeal = (ID => 'B');
		$receive->deal_begin({ type => $type });
		ok(!%incomingDeal && !%outgoingDeal, "answer $type ends the request");
	}
	%currentDeal = (name => 'A');
	$receive->deal_add_other({ nameID => 0, amount => 100 });
	$receive->deal_add_other({ nameID => 0, amount => 300 });
	is($currentDeal{other_zeny}, 300, 'the last sum counts');

	item('Knife [3]', 2, amount => 1);
	item('Apple', 4, amount => 7);
	my $add = sub { forget(); Commands::cmdDeal('deal', "add $_[0]"); return [map { [@$_[1, 2]] } sent('sendDealAddItem')] };
	%currentDeal = (name => 'A');
	is_deeply($add->('"Knife [3]"'), [[2, 1]], 'a name with a digit in it');
	is_deeply($add->('1 3'), [[4, 3]], 'number and amount');
	is_deeply($add->('Apple 5'), [[4, 5]], 'name and amount');
	is_deeply($add->('1 3x'), [], 'a wrong amount');
	is_deeply($add->('Pear'), [], 'no such item');
	is_deeply($add->(''), [], 'no item at all');
	$currentDeal{you_items} = $config{dealMaxItems} || 10;
	is_deeply($add->('Apple'), [], 'the deal is full');
	%currentDeal = ();
}

sub nobodyNear {
	fresh();
	$char->{party}{users} = {};
	@playersID = (undef, '');
	ok(isSafe(), 'the places of the players who left do not count');
	@playersID = (undef, pack('V', 5));
	ok(!isSafe(), 'a player');
	$char->{party}{users}{pack('V', 5)} = {};
	ok(isSafe(), 'one of the party');
	@playersID = ();
}

sub equipByWeight {
	fresh();
	item('Ring', 2);
	$char->{weight_max} = 1000;
	$config{equipAuto_0} = '';
	$config{equipAuto_0_leftAccessory} = 'Ring';
	my $worn = sub {
		($char->{weight}, $config{equipAuto_0_weight}) = @_;
		forget();
		AI::clear();
		$timeout{ai_item_equip_auto} = { time => 0, timeout => 0 };
		AI::CoreLogic::processAutoEquip();
		return scalar sent('sendEquip');
	};
	is($worn->(600, '> 50%'), 1, '60 % of the weight, > 50%');
	is($worn->(600, '50%'), 0, '60 % is not 50%');
	is($worn->(500, '50%'), 1, '50 % is');
	is($worn->(400, '> 50%'), 0, '40 %, > 50%');
	is($worn->(400, '10..45%'), 1, '40 %, 10..45%');
	delete $config{$_} for qw(equipAuto_0 equipAuto_0_leftAccessory equipAuto_0_weight);
}

sub gmNames {
	fresh();
	$config{avoidGM_namePattern} = '(broken';
	my $match = eval { Misc::isGMName('[GM]Test') };
	is($@, '', 'a wrong pattern does not stop the bot');
	ok($match, '... the usual one is used');
	ok(!Misc::isGMName('Player'));
	$config{avoidGM_namePattern} = '^Boss';
	ok(Misc::isGMName('Boss1'));
	ok(!Misc::isGMName('Player'));
	delete $config{avoidGM_namePattern};
}

sub timeouts {
	my $dir = tempdir(CLEANUP => 1);
	my $write = sub { open my $f, '>', "$dir/$_[0]" or die; print $f $_[1]; close $f };
	$write->('timeouts.txt', "# head\nai 1 # how often\nnever 5\nempty\n!include more.txt\n");
	$write->('more.txt', "inner 7\nother 8\n");
	my %t;
	parseTimeouts("$dir/timeouts.txt", \%t);
	is($t{ai}{timeout}, 1);
	$t{ai}{timeout} = 2;
	$t{inner}{timeout} = 9;
	writeDataFileIntact2("$dir/timeouts.txt", \%t);
	open my $f, '<', "$dir/timeouts.txt" or die;
	my $text = do { local $/; <$f> };
	is($text, "# head\nai 2 # how often\nnever 5\nempty\n!include more.txt\ninner 9\n", 'comments and include are kept');
}

sub arguments {
	is_deeply([parseArgs('a  b   c')], [qw(a b c)], 'several spaces');
	is_deeply([parseArgs('a b c', 2)], ['a', 'b c'], 'maximum');
	is_deeply([parseArgs(q{'My Friend' hey  there}, 2)], ['My Friend', 'hey  there'], 'quotes');
	my $pos;
	parseArgs('ab  cd', undef, undef, \$pos);
	is($pos, 4, 'place of the last argument');
}

sub arrows {
	fresh();
	item('Trunk', 2, nameID => 1019);
	@arrowCraftID = (0);
	@skillsID = ('AC_MAKINGARROW');
	%arrowcraft_items = (trunk => 1);
	undef $useArrowCraft;
	local $AI::Timeouts::autoArrow = 1;
	$config{autoMakeArrows} = 1;
	AI::CoreLogic::processAutoMakeArrow();
	is_deeply([sent('sendArrowCraft')], [['sendArrowCraft', 1019]]);
	is(scalar(@arrowCraftID), 0, 'the list is used once');
	delete $config{autoMakeArrows};
}

1;
