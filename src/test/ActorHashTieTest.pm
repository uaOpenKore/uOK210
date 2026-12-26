# A unit test for Tie::ActorHash
package ActorHashTieTest;
use strict;

use Test::More;
use Utils::ActorHashTie;

sub start {
	print "### Starting ActorHashTieTest\n";
	tie my %h, 'Tie::ActorHash';
	my $actor = bless { name => 'Poring' }, 'Actor';
	$h{a} = $actor;
	is($h{a}{name}, 'Poring', 'an actor is kept');
	$h{a}{hits}++;
	is($actor->{hits}, 1, 'and is not copied');

	SKIP: {
		skip 'strays are an error with debugging on', 6 if Tie::ActorHash::DEBUG();
		ok(eval { my $x = $h{b}{name}; !defined $x }, 'reading a field of a missing actor is harmless') or diag($@);
		ok(!exists $h{b}, 'and leaves nothing behind');
		ok(!defined $h{b}, 'neither for a plain read');
		ok(eval { $h{c}{x}{y}++; 1 }, 'writing one is harmless too') or diag($@);
		ok(!defined $h{c}{x}, 'and is forgotten');
		is(join(',', keys %h), 'a', 'no ghosts among the keys');
	}
	%h = ();
	is(scalar(keys %h), 0, 'clear');
}

1;
