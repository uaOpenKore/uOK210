# Korea (kRO)
# Servertype overview: http://wiki.openkore.com/index.php/ServerType
package Network::Receive::ServerType8;

use strict;
use Network::Receive::ServerType0 ();
use base qw(Network::Receive::ServerType0);
use Globals qw($masterServer $monstersList);
use AI ();
use Log qw(message);
use Translation qw(T TF);

sub new {
	my ($class) = @_;
	my $self = $class->SUPER::new;
	$self->{packet_list}{'7B03'} = ['monster_element_mark', 'a4 C', [qw(ID element)]];
	return $self;
}

# uaRO: a hit that a monster resists (under 100%) marks it, and the next hit that
# passes above 100% does double damage and uses the mark up. The server names the
# element a marked monster is weakest to; 0 = no mark (or no element above 100%).
our @MARK_ELEMENTS = qw(none Water Earth Fire Wind Poison Holy Shadow Ghost Undead);

sub monster_element_mark {
	my ($self, $args) = @_;
	my $monster = $monstersList->getByID($args->{ID}) or return;
	my $attack = AI::findAction('attack');
	my $level = defined $attack && AI::args($attack)->{ID} eq $args->{ID} ? 1 : 2;  # the others' only with verbose 2
	my $element = $args->{element} ? $MARK_ELEMENTS[$args->{element}] : undef;
	if (defined $element) {
		$monster->{elementMark} = $element;
		message TF("%s is marked, weakest to %s\n", $monster, $element), "parseMsg_statuslook", $level;
	} elsif (defined delete $monster->{elementMark}) {
		message TF("%s is no longer marked\n", $monster), "parseMsg_statuslook", $level;
	}
}

# Overrided method.
sub received_characters_blockSize {
	if ($masterServer && $masterServer->{charBlockSize}) {
		return $masterServer->{charBlockSize};
	} else {
		return 108;
	}
}

1;
