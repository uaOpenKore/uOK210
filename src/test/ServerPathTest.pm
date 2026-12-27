# Movement and attack range the way the server sees them
package ServerPathTest;
use strict;

use Test::More;
use FindBin qw($RealBin);
use Time::HiRes qw(time);
use Globals;
use Utils;
use Utils::ServerPath qw(:DEFAULT serverPath pathTime pathStepsAt serverLOS serverDistance reachableCells);
use Misc;
use AI;
use AI::Attack;
use Actor::You;
use Actor::Monster;
use AI::Slave;
use AI::SlaveManager;
use AI::Slave::Homunculus;
use Network::Receive;
use Network::Receive::ServerType0;

{
	package ServerPathTest::Field;
	our @ISA = qw(Field);
	package ServerPathTest::Portals;
	sub getItems { $_[0]{items} }
	sub getByID { (grep { $_->{ID} eq $_[1] } @{$_[0]{items}})[0] }
	package ServerPathTest::Sender;
	our $AUTOLOAD;
	our @calls;
	sub AUTOLOAD { (my $n = $AUTOLOAD) =~ s/.*:://; push @calls, [$n, @_[1 .. $#_]] if $n ne 'DESTROY'; return }
	package ServerPathTest::Net;
	sub getState { Network::IN_GAME }
	sub clientAlive { 0 }
}

# A map drawn from the top down, "#" is a wall, "~" a cliff
sub draw {
	my @rows = reverse @_;
	my $width = length $rows[0];
	my $raw = join '', @rows;
	$raw =~ tr/.#~/\0\1\5/;
	return bless { name => 'drawn', baseName => 'drawn', width => $width, height => scalar(@rows),
		rawMap => $raw, dstMap => chr(9) x length($raw) }, 'ServerPathTest::Field';
}

sub cells { join ' ', map { "$_->{x},$_->{y}" } @{$_[0] || []} }
sub at { return { x => $_[0], y => $_[1] } }

# Walking since $since seconds
sub actor {
	my ($class, $pos, $pos_to, $since, $speed) = @_;
	my $actor = $class->new;
	@{$actor}{qw(ID walk_speed pos pos_to)} = (pack('V', 7), $speed || 0.2, $pos, $pos_to || $pos);
	$actor->{time_move} = time - ($since || 0);
	$actor->{time_move_calc} = calcMoveTime($actor);
	return $actor;
}

sub start {
	subtest 'Server path' => sub {
		no warnings 'redefine';
		my @saved = ($messageSender, $net, $field, $portalsList, {%config}, $char,
			$monstersList, $playersList, $slavesList, $npcsList, $petsList);
		$messageSender = bless {}, 'ServerPathTest::Sender';
		$net = bless {}, 'ServerPathTest::Net';
		$portalsList = bless { items => [] }, 'ServerPathTest::Portals';
		$_ = bless { items => [] }, 'ServerPathTest::Portals' for $monstersList, $playersList, $slavesList, $npcsList, $petsList;
		subtest $_->[0] => $_->[1] for (
			['the same as path.c', \&reference], ['position', \&position], ['reachable cells', \&reachable],
			['attack', \&attack], ['meeting position', \&meeting], ['approach', \&approaching],
			['slave', \&slave], ['homunculus', \&homunculus], ['too far (0139)', \&tooFar],
		);
		AI::clear();
		($messageSender, $net, $field, $portalsList) = @saved[0 .. 3];
		%config = %{$saved[4]};
		($char, $monstersList, $playersList, $slavesList, $npcsList, $petsList) = @saved[5 .. 10];
	};
}

sub reference {
	open my $file, '<', "$RealBin/data/serverpath.txt" or die $!;
	<$file>;
	my ($width, $height) = split ' ', scalar <$file>;
	my $raw = '';
	for (1 .. $height) { chomp(my $row = <$file>); $raw .= $row }
	$raw =~ tr/0-9/\0-\11/;
	my $map = { width => $width, height => $height, rawMap => $raw };
	my @dx = (0, -1, -1, -1, 0, 1, 1, 1);
	my @dy = (1, 1, 0, -1, -1, -1, 0, 1);
	my (@paths, @sight, $count);
	while (<$file>) {
		my ($x, $y, $x1, $y1, $los, $dirs) = split;
		my $from = at($x, $y);
		my $to = at($x1, $y1);
		my $want = '';
		if ($dirs ne '-') {
			$want = cells([$from, map { $x += $dx[$_]; $y += $dy[$_]; at($x, $y) } split //, substr $dirs, 1]);
		}
		push @paths, $_ if cells(serverPath($map, $from, $to)) ne $want;
		push @sight, $_ if serverLOS($map, $from, $to) != $los;
		$count++;
	}
	cmp_ok($count, '>', 400, 'all the walks were read');
	is(scalar(@paths), 0, 'paths') or diag @paths[0 .. 2];
	is(scalar(@sight), 0, 'lines of sight') or diag @sight[0 .. 2];
}

sub position {
	$field = draw(
		'..........',
		'..........',
		'..........',
		'...###....',
		'..........',
		'..........');
	# 2,2 is the wall's row: around it, not through it
	my $mob = actor('Actor::Monster', at(1, 1), at(7, 3), 0, 0.2);
	is(cells([calcPosition($mob)]), '1,1', 'the walk has only begun');
	my $path = movePath($mob);
	ok(!(grep { !$field->isWalkable($_->{x}, $_->{y}) } @{$path}), 'the way goes around the wall');
	$mob->{time_move} = time - pathTime([@{$path}[0 .. 3]], 0.2) - 0.05;
	is(cells([calcPosition($mob)]), cells([$path->[3]]), 'three steps later');
	is(cells([calcPosition($mob, 60)]), '7,3', 'at the end');

	$mob = actor('Actor::Monster', at(1, 1), at(4, 1), 0.41, 0.2);
	is(cells([calcPosition($mob)]), '3,1', 'two straight steps take 0.4 s');
	$mob = actor('Actor::Monster', at(0, 3), at(2, 5), 0.27, 0.2);
	is(cells([calcPosition($mob)]), '0,3', 'a diagonal step lasts 1.4 of a straight one');
	$mob->{time_move} = time - 0.29;
	is(cells([calcPosition($mob)]), '1,4', '... and not more');
	$mob->{time_move_calc} = 0;
	is(cells([calcPosition($mob)]), '2,5', 'an actor that was moved at once is there');
	$field = undef;
	$mob = actor('Actor::Monster', at(1, 1), at(3, 2), 0.3, 0.2);
	is(cells([calcPosition($mob)]), '2,2', 'works without a map');
}

sub reachable {
	$field = draw(
		'.......',
		'.......',
		'.###...',
		'.#.#...',
		'.###...',
		'.......',
		'.......');
	my %cell = map { ("$_->[0],$_->[1]" => $_->[2]) } @{reachableCells($field, at(0, 3), 20)};
	is($cell{'0,3'}, 0, 'the start');
	is($cell{'0,5'}, 2, 'two steps up');
	ok(!exists $cell{'2,3'}, 'closed in');
	ok(!exists $cell{'1,2'}, 'a wall');
	is($cell{'4,3'}, 8, 'the corners are not cut');
	is(scalar(@{reachableCells($field, at(0, 3), 1)}), 3, 'the limit of steps');
}

sub attack {
	$field = draw(
		'..........',
		'..........',
		'..#...~...',
		'..#...~...',
		'..........',
		'..........');
	is(canAttack(at(4, 1), at(5, 1), 1), 1, 'side by side');
	is(canAttack(at(1, 0), at(3, 2), 2.5), 1, 'two cells across are two cells for the server');
	is(canAttack(at(0, 1), at(4, 1), 3), 0, 'too far');
	is(canAttack(at(1, 2), at(3, 2), 9), -1, 'a wall');
	is(canAttack(at(5, 2), at(7, 2), 9), 1, 'over a cliff');
	is(canAttack(at(4, 2), at(8, 2), 9, 0), -1, "... unless it is not wanted");
}

sub meeting {
	$field = draw(
		'....................',
		'....................',
		'.........#..........',
		'.........#..........',
		'.........#..........',
		'.........#..........',
		'.........#..........',
		'....................',
		'....................',
		'....................');
	delete $config{attackMinPortalDistance};
	$char = actor('Actor::You', at(7, 5));
	my $mob = actor('Actor::Monster', at(11, 5));

	my $spot = meetingPosition($char, $mob, 9);
	is(canAttack($spot, $mob->{pos}, 9), 1, 'an archer sees the target from there');
	my $time = pathTime(serverPath($field, $char->{pos}, $spot), 1);
	cmp_ok($time, '<', 6, '... and it is near');

	$spot = meetingPosition($char, $mob, 1.5);
	is(serverDistance($spot, $mob->{pos}), 1, 'a swordsman comes close');
	$spot = meetingPosition($char, $mob, 9, minDistance => 5);
	cmp_ok(serverDistance($spot, $mob->{pos}), '>=', 5, 'not closer than asked');

	# The monster walks towards us along the bottom
	$char = actor('Actor::You', at(2, 1));
	$mob = actor('Actor::Monster', at(14, 1), at(4, 1), 0, 0.2);
	$spot = meetingPosition($char, $mob, 1.5);
	cmp_ok($spot->{x}, '<=', 8, 'meets it half way') or diag explain $spot;

	# It walks away faster than we do: go to where it stops
	$mob = actor('Actor::Monster', at(5, 1), at(15, 1), 0, 0.1);
	$spot = meetingPosition($char, $mob, 1.5);
	is(serverDistance($spot, at(15, 1)), 1, 'follows it to the end of its way');

	# Running away
	$char = actor('Actor::You', at(5, 7), undef, 0, 0.1);
	$mob = actor('Actor::Monster', at(7, 7), undef, 0, 0.2);
	$spot = meetingPosition($char, $mob, 9, minDistance => 5, run => 1);
	cmp_ok(serverDistance($spot, $mob->{pos}), '>=', 5, 'far enough');
	is(canAttack($spot, $mob->{pos}, 9), 1, 'can shoot from there');
	cmp_ok($spot->{x}, '<', 5, 'not past the monster');

	# A leader and portals
	$char = actor('Actor::You', at(15, 1));
	$mob = actor('Actor::Monster', at(15, 8));
	$spot = meetingPosition($char, $mob, 4, near => at(19, 4), nearDistance => 2);
	cmp_ok(serverDistance($spot, at(19, 4)), '<=', 2, 'stays with the leader');
	$portalsList->{items} = [{ pos => at(15, 4) }];
	$config{attackMinPortalDistance} = 2;
	$spot = meetingPosition($char, $mob, 4);
	cmp_ok(Utils::distance($spot, at(15, 4)), '>', 2, 'not at the portal');
	$portalsList->{items} = [{ pos => at(15, 8) }];
	$config{attackMinPortalDistance} = 5;
	ok(meetingPosition($char, $mob, 1.5), 'at the portal if there is no other place');
	$portalsList->{items} = [];

	$field = draw('.....#...', '.....#...', '.....#...', '.....#...');
	$char = actor('Actor::You', at(1, 1));
	ok(!meetingPosition($char, actor('Actor::Monster', at(7, 1)), 1.5), 'no way');
}

sub approaching {
	$field = draw(('.' x 40) x 12);
	delete $config{follow};
	$char = actor('Actor::You', at(2, 2));
	my $mob = actor('Actor::Monster', at(20, 2));
	%monsters = ($mob->{ID} => $mob);
	$monstersList->{items} = [$mob];
	my $begin = sub {
		AI::clear();
		AI::queue('attack', { ID => $mob->{ID}, ai_attack_giveup => { time => time, timeout => 6 } });
		AI::Attack::approach($char, $mob, meetingPosition($char, $mob, 1.5), 1.5, 1);
		undef $AI::Temp::attack_route_adjust;
	};
	my $walking = sub { undef $AI::Temp::attack_route_adjust; AI::Attack::process(); return AI::action eq 'route' };

	$begin->();
	ok($walking->(), 'on the way');
	$mob->{time_move} = time;
	ok($walking->(), 'the monster moved to the same place');
	@{$mob}{qw(pos pos_to time_move)} = (at(20, 2), at(20, 3), time);
	$mob->{time_move_calc} = calcMoveTime($mob);
	ok($walking->(), 'a step aside, it can still be hit');
	@{$mob}{qw(pos pos_to time_move)} = (at(20, 3), at(28, 9), time);
	$mob->{time_move_calc} = calcMoveTime($mob);
	AI::args(1)->{attackMainTimeout} = time + 5;
	ok(!$walking->(), 'it turned away');
	is(AI::action, 'attack', '... but we go on attacking');

	$mob = actor('Actor::Monster', at(20, 2));
	%monsters = ($mob->{ID} => $mob);
	$monstersList->{items} = [$mob];
	$begin->();
	AI::args(1)->{attackMainTimeout} = time + 5;
	@{$char}{qw(pos pos_to time_move time_move_calc)} = (at(19, 2), at(19, 2), time, 0);
	ok(!$walking->(), 'close enough already');
	%monsters = ();
}

sub slave {
	$field = draw(('.' x 40) x 12);
	$char = actor('Actor::You', at(2, 4));
	my $homun = actor("Actor::Slave", at(2, 2));
	bless $homun, 'AI::Slave::Homunculus';
	$homun->{ID} = pack('V', 9);
	$homun->{configPrefix} = 'homunculus_';
	$homun->{slave_ai_seq} = [];
	$homun->{slave_ai_seq_args} = [];
	local @config{qw(homunculus_attackDistance homunculus_attackMaxDistance homunculus_runFromTarget)} = (1.5, 1.5, 0);
	my $mob = actor('Actor::Monster', at(10, 2));
	%monsters = ($mob->{ID} => $mob);
	$monstersList->{items} = [$mob];
	$homun->queue("attack", { ID => $mob->{ID}, unstuck => { timeout => 1.5 }, ai_attack_giveup => { time => time, timeout => 6 } });
	$homun->processAttack();
	is($homun->action, 'route', 'goes to the monster');
	is(serverDistance($homun->args(1)->{approach}{spot}, at(10, 2)), 1, '... next to it');
	@{$homun}{qw(pos pos_to time_move_calc)} = (at(9, 2), at(9, 2), 0);
	undef $homun->{slave_attack_route_adjust};
	@ServerPathTest::Sender::calls = ();
	$homun->processAttack();
	is($homun->action, 'attack', 'stops when it is there');
	ok((grep { $_->[0] =~ /Attack|Action/i } @ServerPathTest::Sender::calls), '... and hits') or diag explain \@ServerPathTest::Sender::calls;
	%monsters = ();
}

# 0230 names a homunculus that is not on the screen, a dead one for example
sub homunculus {
	$field = draw(('.' x 40) x 12);
	$char = actor('Actor::You', at(2, 2));
	Network::Receive::homunculus_info(undef, { type => 0, state => 0, ID => pack('V', 77), val => 0 });
	is($char->{homunculus}{configPrefix}, 'homunculus_', 'its settings are used');
	isa_ok($char->{slaves}{pack('V', 77)}, 'AI::Slave::Homunculus');
}

sub tooFar {
	$field = draw(('.' x 40) x 12);
	$char = actor('Actor::You', at(2, 2));
	my $mob = actor('Actor::Monster', at(20, 2), at(30, 2), 0.5);
	Misc::placeActor($mob, at(19, 2));
	is(cells([$mob->{pos}, $mob->{pos_to}]), '19,2 30,2', 'a walking monster goes on from there');
	is(cells([calcPosition($mob)]), '19,2');
	Misc::placeActor($char, at(4, 4));
	is(cells([$char->{pos}, $char->{pos_to}, calcPosition($char)]), '4,4 4,4 4,4', 'who stands, stands there');
}

1;
