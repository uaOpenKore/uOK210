#########################################################################
#  OpenKore - Movement and attack range the way the map server sees them
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#########################################################################
##
# MODULE DESCRIPTION: Server side path and line of sight
#
# The server only tells where a walk begins and where it ends. Which cells the
# actor passes on the way, how long that takes, and whether a hit reaches the
# target are decided by path.c on the server. This module does the same
# calculations, step by step, so that the bot and the server agree.
#
# It is plain Perl on purpose: XSTools does not have to be rebuilt for it.
package Utils::ServerPath;

use strict;
use Exporter;
use base qw(Exporter);

our @EXPORT_OK = qw(serverPath straightPath pathTime pathStepsAt serverLOS serverDistance reachableCells);

# The longest walk the server accepts, in cells (MAX_WALKPATH)
use constant MAX_PATH => 32;
use constant INDEX_MASK => MAX_PATH * MAX_PATH - 1;
use constant MAX_HEAP => 150;
# A diagonal step lasts 14/10 of a straight one
use constant DIAGONAL => 1.4;

# Fields of a search node
use constant { X => 0, Y => 1, DIST => 2, BEFORE => 3, COST => 4, CLOSED => 5 };

##
# int serverDistance(Hash* a, Hash* b)
#
# Distance in cells as the server measures it: the longer of the two axes.
sub serverDistance {
	my ($a, $b) = @_;
	my $dx = abs($a->{x} - $b->{x});
	my $dy = abs($a->{y} - $b->{y});
	return $dx > $dy ? $dx : $dy;
}

# The server does not let anyone stand on the last column and row of a map
sub _blocked {
	my ($field, $x, $y) = @_;
	return 1 if $x < 0 || $y < 0 || $x >= $field->{width} - 1 || $y >= $field->{height} - 1;
	my $type = ord(substr($field->{rawMap}, $y * $field->{width} + $x, 1));
	return $type == 1 || $type == 5;
}

##
# Array* serverPath(Field field, Hash* from, Hash* to)
#
# Returns the cells an actor walks through, both ends included, or undef if the
# server would refuse the walk.
sub serverPath {
	my ($field, $from, $to) = @_;
	my ($x0, $y0, $x1, $y1) = ($from->{x}, $from->{y}, $to->{x}, $to->{y});

	return [{ x => $x0, y => $y0 }] if $x0 == $x1 && $y0 == $y1;
	return if _blocked($field, $x0, $y0) || _blocked($field, $x1, $y1);

	# First diagonally, then straight. Used whenever nothing is in the way.
	my $dx = $x1 <=> $x0;
	my $dy = $y1 <=> $y0;
	my ($x, $y) = ($x0, $y0);
	my @path = ({ x => $x0, y => $y0 });
	while (@path <= MAX_PATH) {
		$x += $dx;
		$y += $dy;
		push @path, { x => $x, y => $y };
		$dx = 0 if $x == $x1;
		$dy = 0 if $y == $y1;
		last if (!$dx && !$dy) || _blocked($field, $x, $y);
	}
	return \@path if $x == $x1 && $y == $y1;

	return _search($field, $x0, $y0, $x1, $y1);
}

# A* of path_search_real(), including the order in which equal cells are taken
sub _search {
	my ($field, $x0, $y0, $x1, $y1) = @_;
	my @node;
	my @heap;

	my $start = ($x0 + $y0 * MAX_PATH) & INDEX_MASK;
	$node[$start] = [$x0, $y0, 0, 0, (abs($x1 - $x0) + abs($y1 - $y0)) * 10, 0];
	_heapPush(\@heap, \@node, $start);

	my $current;
	while (1) {
		return if !@heap;
		$current = _heapPop(\@heap, \@node);
		my ($x, $y, $dist, undef, $cost) = @{$node[$current]};
		last if $x == $x1 && $y == $y1;
		$dist += 10;

		my $full = 0;
		my $up    = !_blocked($field, $x, $y + 1);
		my $left  = !_blocked($field, $x - 1, $y);
		my $down  = !_blocked($field, $x, $y - 1);
		my $right = !_blocked($field, $x + 1, $y);
		my $cUp    = $y >= $y1 ? 20 : 0;
		my $cLeft  = $x <= $x1 ? 20 : 0;
		my $cDown  = $y <= $y1 ? 20 : 0;
		my $cRight = $x >= $x1 ? 20 : 0;

		$full += _add(\@heap, \@node, $x, $y + 1, $dist, $current, $cost + $cUp) if $up;
		$full += _add(\@heap, \@node, $x - 1, $y, $dist, $current, $cost + $cLeft) if $left;
		$full += _add(\@heap, \@node, $x, $y - 1, $dist, $current, $cost + $cDown) if $down;
		$full += _add(\@heap, \@node, $x + 1, $y, $dist, $current, $cost + $cRight) if $right;
		$full += _add(\@heap, \@node, $x - 1, $y + 1, $dist + 4, $current, $cost + $cLeft + $cUp - 6)
			if $left && $up && !_blocked($field, $x - 1, $y + 1);
		$full += _add(\@heap, \@node, $x - 1, $y - 1, $dist + 4, $current, $cost + $cLeft + $cDown - 6)
			if $left && $down && !_blocked($field, $x - 1, $y - 1);
		$full += _add(\@heap, \@node, $x + 1, $y - 1, $dist + 4, $current, $cost + $cRight + $cDown - 6)
			if $right && $down && !_blocked($field, $x + 1, $y - 1);
		$full += _add(\@heap, \@node, $x + 1, $y + 1, $dist + 4, $current, $cost + $cRight + $cUp - 6)
			if $right && $up && !_blocked($field, $x + 1, $y + 1);

		$node[$current][CLOSED] = 1;
		return if $full || @heap >= MAX_HEAP - 5;
	}

	my @path;
	for (my $i = $current; $i != $start; $i = $node[$i][BEFORE]) {
		unshift @path, { x => $node[$i][X], y => $node[$i][Y] };
		return if @path >= MAX_PATH;
	}
	return [{ x => $x0, y => $y0 }, @path];
}

# Returns 1 when the cell needs a slot that another cell already holds: the
# server gives the search up then.
sub _add {
	my ($heap, $node, $x, $y, $dist, $before, $cost) = @_;
	# An empty slot of the server's table reads as the cell 0, 0: it is never taken
	return 0 if !$x && !$y;
	my $i = ($x + $y * MAX_PATH) & INDEX_MASK;
	my $n = $node->[$i];
	if ($n) {
		return 1 if $n->[X] != $x || $n->[Y] != $y;
		if ($n->[DIST] > $dist) {
			@{$n}[DIST, BEFORE, COST] = ($dist, $before, $cost);
			if ($n->[CLOSED]) {
				_heapPush($heap, $node, $i);
			} else {
				my $h = 0;
				$h++ while $heap->[$h] != $i;
				_heapUp($heap, $node, $h, $i);
			}
			$n->[CLOSED] = 0;
		}
		return 0;
	}
	$node->[$i] = [$x, $y, $dist, $before, $cost, 0];
	_heapPush($heap, $node, $i);
	return 0;
}

sub _heapUp {
	my ($heap, $node, $h, $index) = @_;
	my $cost = $node->[$index][COST];
	while ($h > 0) {
		my $parent = ($h - 1) >> 1;
		last if $cost >= $node->[$heap->[$parent]][COST];
		$heap->[$h] = $heap->[$parent];
		$h = $parent;
	}
	$heap->[$h] = $index;
}

sub _heapPush {
	my ($heap, $node, $index) = @_;
	_heapUp($heap, $node, scalar(@{$heap}), $index);
}

sub _heapPop {
	my ($heap, $node) = @_;
	my $top = $heap->[0];
	my $last = pop @{$heap};
	my $size = @{$heap};
	return $top if !$size;

	my $h = 0;
	my $k = 2;
	# The slot of the element taken off the end still counts while going down
	$heap->[$size] = $last;
	while ($k < $size) {
		$k-- if $node->[$heap->[$k]][COST] > $node->[$heap->[$k - 1]][COST];
		$heap->[$h] = $heap->[$k];
		$h = $k;
		$k = $k * 2 + 2;
	}
	if ($k == $size) {
		$heap->[$h] = $heap->[$k - 1];
		$h = $k - 1;
	}
	$#{$heap} = $size - 1;
	_heapUp($heap, $node, $h, $last);
	return $top;
}

##
# Array* straightPath(Hash* from, Hash* to)
#
# The path without looking at walls: diagonally first, then straight.
sub straightPath {
	my ($from, $to) = @_;
	my ($x, $y) = @{$from}{qw(x y)};
	my @path = ({ x => $x, y => $y });
	while ($x != $to->{x} || $y != $to->{y}) {
		$x += $to->{x} <=> $x;
		$y += $to->{y} <=> $y;
		push @path, { x => $x, y => $y };
	}
	return \@path;
}

##
# float pathTime(Array* path, float speed)
# speed: seconds per straight step ($actor->{walk_speed}).
#
# Returns the time it takes to walk the whole path.
sub pathTime {
	my ($path, $speed) = @_;
	my $time = 0;
	for my $i (1 .. $#{$path}) {
		my $diagonal = $path->[$i]{x} != $path->[$i - 1]{x} && $path->[$i]{y} != $path->[$i - 1]{y};
		$time += $diagonal ? $speed * DIAGONAL : $speed;
	}
	return $time;
}

##
# int pathStepsAt(Array* path, float speed, float time)
#
# Returns the index of the cell the actor stands on $time seconds after the
# walk began. The server moves an actor at the end of a step.
sub pathStepsAt {
	my ($path, $speed, $time) = @_;
	return $#{$path} if $speed <= 0;
	for my $i (1 .. $#{$path}) {
		my $diagonal = $path->[$i]{x} != $path->[$i - 1]{x} && $path->[$i]{y} != $path->[$i - 1]{y};
		$time -= $diagonal ? $speed * DIAGONAL : $speed;
		# The sum of many steps must not lose the last one to rounding
		return $i - 1 if $time < -1e-6;
	}
	return $#{$path};
}

##
# boolean serverLOS(Field field, Hash* from, Hash* to)
#
# Whether a hit from one cell reaches the other: path_search_long() of the server.
# Only walls stop it, cliffs and water do not.
sub serverLOS {
	my ($field, $from, $to) = @_;
	my ($x0, $y0, $x1, $y1) = ($from->{x}, $from->{y}, $to->{x}, $to->{y});
	my $dx = $x1 - $x0;
	if ($dx < 0) {
		($x0, $x1, $y0, $y1) = ($x1, $x0, $y1, $y0);
		$dx = -$dx;
	}
	my $dy = $y1 - $y0;
	my $weight = $dx > abs($dy) ? $dx : abs($dy);
	my ($width, $height) = @{$field}{qw(width height)};
	my ($wx, $wy) = (0, 0);

	my $wall = sub {
		my ($x, $y) = @_;
		return 0 if $x < 0 || $y < 0 || $x >= $width - 1 || $y >= $height - 1;
		return ord(substr($field->{rawMap}, $y * $width + $x, 1)) == 1;
	};

	return 0 if $wall->($x1, $y1);
	while ($x0 != $x1 || $y0 != $y1) {
		return 0 if $wall->($x0, $y0);
		$wx += $dx;
		$wy += $dy;
		if ($wx >= $weight) {
			$wx -= $weight;
			$x0++;
		}
		if ($wy >= $weight) {
			$wy -= $weight;
			$y0++;
		} elsif ($wy < 0) {
			$wy += $weight;
			$y0--;
		}
	}
	return 1;
}

##
# Array* reachableCells(Field field, Hash* from, int maxSteps)
#
# Returns every cell that can be reached within maxSteps steps, the nearest
# first: [x, y, cost, steps], where cost is the walking time in straight steps.
# One pass over the neighbourhood instead of one path search for each cell.
sub reachableCells {
	my ($field, $from, $maxSteps) = @_;
	my ($width, $x0, $y0) = ($field->{width}, $from->{x}, $from->{y});
	return [] if _blocked($field, $x0, $y0);

	# Costs are small integers (10 straight, 14 diagonal), so buckets are enough
	my %best = ($y0 * $width + $x0 => 0);
	my @bucket = ([[$x0, $y0, 0, 0]]);
	my (@cells, %done, %open);
	my $free = sub {
		my ($x, $y) = @_;
		my $key = $y * $width + $x;
		$open{$key} = _blocked($field, $x, $y) ? 0 : 1 if !defined $open{$key};
		return $open{$key};
	};

	for (my $cost = 0; $cost < @bucket; $cost++) {
		foreach my $cell (@{$bucket[$cost] || []}) {
			my ($x, $y, undef, $steps) = @{$cell};
			next if $done{$y * $width + $x}++;
			push @cells, [$x, $y, $cost / 10, $steps];
			next if $steps >= $maxSteps;

			my ($left, $right, $down, $up) = ($free->($x - 1, $y), $free->($x + 1, $y), $free->($x, $y - 1), $free->($x, $y + 1));
			foreach my $step (
				[-1, 0, $left, 10], [1, 0, $right, 10], [0, -1, $down, 10], [0, 1, $up, 10],
				[-1, -1, $left && $down, 14], [-1, 1, $left && $up, 14],
				[1, -1, $right && $down, 14], [1, 1, $right && $up, 14],
			) {
				my ($sx, $sy, $ok, $price) = @{$step};
				next if !$ok;
				my ($nx, $ny) = ($x + $sx, $y + $sy);
				next if $sx && $sy && !$free->($nx, $ny);
				my $key = $ny * $width + $nx;
				my $new = $cost + $price;
				next if defined $best{$key} && $best{$key} <= $new;
				$best{$key} = $new;
				push @{$bucket[$new]}, [$nx, $ny, $new, $steps + 1];
			}
		}
	}
	return \@cells;
}

1;
