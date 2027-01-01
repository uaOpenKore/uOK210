#########################################################################
#  OpenKore - bProxy: play the character of a running BornRok client
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#########################################################################
##
# MODULE DESCRIPTION: Connection through a BornRok client (bProxy)
#
# BornRok is logged in and keeps the server connection. OpenKore attaches to
# it (config.txt: bProxy, bProxy_login, bProxy_password), gets the present
# state of the character and then every packet of the server; its own packets
# go out over BornRok's connection. No login to the server takes place, so
# the character does not leave the game when the bot comes or goes.
#
# BornRok decides whose turn it is: while the player does something, has the
# bot paused or a map loads, the AI stands still (see held()).
#
# BornRok can also start this bot itself (its bot window). Then the address
# and the password come in the environment variable BORNROK_BOT
# ("host:port login password") instead of config.txt, the commands typed in
# the window come over the same connection, and the bot ends with BornRok.
#
# The protocol is described in BornRok's docs/bproxy.md. A frame is
# u8 type, u32le length, payload.
package Network::BProxy;

use strict;
use Network::DirectConnection;
use base qw(Network::DirectConnection);
use Digest::MD5 qw(md5);
use IO::Socket::INET;
use Time::HiRes qw(time);

use Globals;
use Log qw(message warning error debug);
use Network;
use Network::Receive;
use Network::Send ();
use Plugins;
use Utils qw(dataWaiting timeOut existsInList);
use Utils::Exceptions;
use I18N qw(bytesToString UTF8ToString);
use Translation;
use Field;
use Actor::You;

use constant {
	VERSION => 1,
	DEFAULT_PORT => 6900,
	RETRY => 5,
	LOGIN_TIMEOUT => 10,
	# what 'P' says
	FREE => 0,
	PLAYER => 1,
	PAUSED => 2,
	LOADING => 3,
};

# Longer than this in the player's hands: what the AI was doing is out of date.
use constant STALE => 1;

sub new {
	my ($class) = @_;
	my $self = $class->SUPER::new();
	$self->{buf} = '';
	$self->{hold} = LOADING;
	$self->{nextTry} = 0;
	return $self;
}

##
# boolean Network::BProxy::inUse()
#
# Whether the bot has to play over a BornRok client.
sub inUse {
	return $config{bProxy} || $ENV{BORNROK_BOT};
}

# Address, login and password.
sub _settings {
	return split / /, $ENV{BORNROK_BOT} if ($ENV{BORNROK_BOT});
	my ($login, $password) = @config{qw(bProxy_login bProxy_password)};
	$login = 'bLogin' if (!defined $login || $login eq '');
	$password = 'bPassword' if (!defined $password || $password eq '');
	return ($config{bProxy}, $login, $password);
}

##
# boolean $net->held()
#
# Whether the AI has to stand still now.
sub held {
	my ($self) = @_;
	return !$self->{ready} || $self->{hold} != FREE;
}

# BornRok is the one to leave the game; we only let go of it.
sub serverDisconnect {
	my ($self) = @_;
	$self->_drop() if ($self->{remote_socket});
}

sub serverSend {
	my ($self, $msg) = @_;
	return unless ($self->serverAlive && $self->{ready});
	Plugins::callHook("Network::serverSend/pre", { msg => \$msg }) if (Plugins::hasHook("Network::serverSend/pre"));
	return unless (defined $msg && length $msg);
	# BornRok throws away what comes while it is not our turn
	return if ($self->{hold} != FREE);
	$self->_send('R', $msg);
	Plugins::callHook("Network::serverSend", { msg => $msg }) if (Plugins::hasHook("Network::serverSend"));
}

# Server packets up to the next frame that changes something here: the caller
# handles them before the next call goes on.
sub serverRecv {
	my ($self) = @_;
	$self->_read();
	my $data = '';
	while (my ($type, $payload) = $self->_nextFrame(length $data)) {
		if ($type eq 'R') {
			$data .= $payload if ($self->{attached});
		} else {
			$self->_onFrame($type, $payload);
		}
	}
	return undef unless (length $data);
	Plugins::callHook("Network::serverRecv", { msg => \$data }) if (Plugins::hasHook("Network::serverRecv"));
	return $data;
}

sub checkConnection {
	my ($self) = @_;
	return if ($Settings::no_connect);

	if ($self->serverAlive) {
		if (!$self->{attached} && time - $self->{since} > LOGIN_TIMEOUT) {
			error T("bProxy: BornRok does not answer.\n"), "connection";
			$self->_drop();
		}
		return;
	}
	$self->_drop() if ($self->{remote_socket});
	return if (time < $self->{nextTry});
	$self->{nextTry} = time + RETRY;

	my ($host, $port) = split /:/, (_settings())[0], 2;
	$port ||= DEFAULT_PORT;
	message TF("bProxy: connecting to BornRok (%s:%s)... ", $host, $port), "connection";
	my $sock = new IO::Socket::INET(PeerAddr => $host, PeerPort => $port, Proto => 'tcp', Timeout => 4);
	if (!$sock) {
		error TF("couldn't connect: %s (error code %d)\n", "$!", int($!)), "connection";
		$quit = 1 if ($ENV{BORNROK_BOT});
		return;
	}
	message T("connected\n"), "connection";
	binmode $sock;
	$self->{remote_socket} = $sock;
	$self->{since} = time;
	$self->{buf} = '';
}

######################
## Private
######################

sub _send {
	my ($self, $type, $payload) = @_;
	my $out = $type . pack('V', length $payload) . $payload;
	while (length $out) {
		my $n = syswrite($self->{remote_socket}, $out);
		if (!$n) {
			next if ($!{EINTR});
			$self->{broken} = 1;	# closed on the next read
			return;
		}
		substr($out, 0, $n, '');
	}
}

sub _read {
	my ($self) = @_;
	return unless ($self->{remote_socket});
	while ($self->{broken} || dataWaiting(\$self->{remote_socket})) {
		my $n = $self->{broken} ? 0 : sysread($self->{remote_socket}, $self->{buf}, 65536, length $self->{buf});
		next if ($n);
		message T("bProxy: BornRok closed the connection.\n"), "connection" if ($self->{attached});
		$self->_drop();
		return;
	}
}

# The next complete frame. With server packets collected already, only frames
# that go well with them: the rest waits until those are handled.
sub _nextFrame {
	my ($self, $collected) = @_;
	return if (length $self->{buf} < 5);
	my ($type, $len) = unpack('a V', $self->{buf});
	return if (length $self->{buf} < 5 + $len);
	return if ($collected && $type ne 'R');
	my $payload = substr($self->{buf}, 5, $len);
	substr($self->{buf}, 0, 5 + $len, '');
	return ($type, $payload);
}

sub _onFrame {
	my ($self, $type, $payload) = @_;
	if ($type eq 'H') {
		my ($version, $nonce) = unpack('C a16', $payload);
		if ($version != VERSION) {
			error TF("bProxy: BornRok speaks version %s, this bot version %s. Update the older one.\n", $version, VERSION), "connection";
			$self->_drop();
			$self->{nextTry} = time + 60;
			return;
		}
		my (undef, $login, $password) = _settings();
		my $secret = "$login\n$password";
		utf8::encode($secret) if (utf8::is_utf8($secret));
		$self->_send('F', pack('C', 1));	# we know 7B03, the element marks; an older BornRok ignores it
		$self->_send('L', md5($nonce . $secret));

	} elsif ($type eq 'A') {
		if (unpack('C', $payload)) {
			$self->{attached} = 1;
			message T("bProxy: attached, waiting for a character in the game.\n"), "connection";
		} else {
			error T("bProxy: wrong login or password (bProxy_login, bProxy_password).\n"), "connection";
			$self->_drop();
			$self->{nextTry} = time + 30;
		}

	} elsif ($type eq 'C') {
		my $line = eval { UTF8ToString($payload) };
		$interface->queueInput($line) if (defined $line && $ENV{BORNROK_BOT} && $interface->can('queueInput'));

	} elsif ($type eq 'P') {
		$self->_onHold(unpack('C', $payload));

	} elsif ($type eq 'S') {
		$self->_enterGame(map { my ($k, $v) = split /=/, $_, 2; ($k => $v) } grep { /=/ } split /\n/, $payload);

	} elsif ($type eq 'E') {
		$self->{ready} = 1;
		message T("bProxy: got the state of the character, the bot plays.\n"), "connection";
		Plugins::callHook('in_game');

	} elsif ($type eq 'X') {
		message T("bProxy: the character left the game, waiting.\n"), "connection";
		$self->_leaveGame();
	}
}

sub _onHold {
	my ($self, $hold) = @_;
	return if ($hold == $self->{hold});
	my $was = $self->{hold};
	$self->{hold} = $hold;
	if ($hold == PAUSED) {
		message T("bProxy: paused in BornRok.\n"), "connection";
	} elsif ($was == PAUSED) {
		message T("bProxy: goes on.\n"), "connection";
	}
	debug "bProxy: hold $was -> $hold\n", "connection";
	if ($was == FREE) {
		$self->{heldSince} = time;
	} elsif ($hold == FREE && $was != LOADING && $char && time - $self->{heldSince} > STALE) {
		# The character stands elsewhere now and the target may be gone: decide anew. What was planned
		# further (storageAuto, buyAuto, ...) finds its way again from here.
		AI::clear(qw(move route mapRoute attack take items_take skill_use sitting standing));
		AI::SlaveManager::clear();
	}
}

# What the login and the character select tell a bot of its own.
sub _enterGame {
	my ($self, %who) = @_;
	$masterServer = $masterServers{$config{master}};
	eval {
		$packetParser = Network::Receive->create($self, $masterServer->{serverType});
		$messageSender = Network::Send->create($self, $masterServer->{serverType});
	};
	if ($@) {
		$interface->errorDialog("$@");
		$quit = 1;
		return;
	}
	$incomingMessages->clear();
	undef $conState_tries;

	$accountID = pack('V', $who{account});
	$charID = pack('V', $who{char});
	$accountSex = $accountSex2 = $who{sex};
	$config{char} = 0 if (!defined $config{char} || $config{char} !~ /^\d+$/);

	# Another character than before: nothing of the old one stays.
	my $same = $char && $char->{ID} eq $accountID && $char->{charID} eq $charID;
	AI::clear() unless ($same);
	@chars = ();
	my $you = $chars[$config{char}] = $same ? $char : new Actor::You;
	$char = $you;
	$you->{ID} = $accountID;
	$you->{charID} = $charID;
	$you->{nameID} = $who{account};
	$you->{name} = bytesToString($who{name});
	$you->{sex} = $who{sex};
	$you->{jobID} = $who{job};
	$you->{hair_style} = $who{hair};
	$you->{hair_color} = $who{haircolor};
	$you->{clothes_color} = $who{clothescolor};
	$you->{lv} = $who{lv};
	$you->{lv_job} = $who{joblv};
	$you->{exp} = $who{exp};
	$you->{exp_job} = $who{jobexp};
	$you->{exp_max} = $who{nextexp};
	$you->{exp_job_max} = $who{nextjobexp};
	$you->{zeny} = $who{zeny};
	$you->{hp} = $who{hp};
	$you->{hp_max} = $who{maxhp};
	$you->{sp} = $who{sp};
	$you->{sp_max} = $who{maxsp};
	$you->{weight} = $who{weight};
	$you->{weight_max} = $who{maxweight};
	$you->{walk_speed} = $who{speed} / 1000 if ($who{speed});

	(my $map = $who{map}) =~ s/\..*//;
	my ($base) = Field::nameToBaseName(undef, $map);
	if (!$field || $map ne $field->name()) {
		eval { $field = new Field(name => $map); };
		if (my $e = caught('FileNotFoundException', 'IOException')) {
			error TF("Cannot load field %s: %s\n", $base, $e);
			undef $field;
		} elsif ($@) {
			die $@;
		}
	}
	main::initStatVars();
	main::initConnectVars();
	my %coords = (x => $who{x}, y => $who{y});
	$you->{pos} = {%coords};
	$you->{pos_to} = {%coords};
	$you->{look} = {head => 0, body => $who{dir}};
	$you->{sitting} = 1 if ($who{sitting});
	$you->{dead} = 1 if ($who{dead});
	$self->setState(Network::IN_GAME);
	$timeout{ai}{time} = time;
	Misc::checkAllowedMap($base);
	message TF("bProxy: %s on %s (%s, %s)\n", $you->{name}, $map, $who{x}, $who{y}), "connection";
}

sub _leaveGame {
	my ($self) = @_;
	my $was = $self->getState();
	$self->{ready} = 0;
	return if ($was != Network::IN_GAME);
	Plugins::callHook('disconnected');
	$self->setState(Network::NOT_CONNECTED);
}

sub _drop {
	my ($self) = @_;
	close($self->{remote_socket}) if ($self->{remote_socket});
	delete $self->{remote_socket};
	$self->{buf} = '';
	$self->{attached} = $self->{broken} = 0;
	$self->{hold} = LOADING;
	$self->{nextTry} = $self->{since} ? time + RETRY : 0;	# at once the first time
	$quit = 1 if ($ENV{BORNROK_BOT} && $self->{since});	# BornRok is gone or has let go of its bot
	$self->_leaveGame();
}

1;
