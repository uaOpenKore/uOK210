#########################################################################
#  OpenKore - Packet sending
#  This module contains functions for sending packets to the server.
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  Basically, this means that you're allowed to modify and distribute
#  this software. However, if you distribute modified versions, you MUST
#  also distribute the source code.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#
#  $Revision$
#  $Id$
########################################################################
# Korea (kRO), before February 2007
# The majority of private servers on Dec 2007; packet_ver 22 of eAthena
# Servertype overview: http://wiki.openkore.com/index.php/ServerType
package Network::Send::ServerType8;

use strict;
use Globals qw($accountID $sessionID $sessionID2 $accountSex $char $charID %config %guild @chars $masterServer $syncSync $net);
use Network::Send::ServerType0;
use base qw(Network::Send::ServerType0);
use Log qw(message warning error debug);
use I18N qw(stringToBytes);
use Utils qw(getTickCount getHex getCoordString);
use Settings qw(%sys);
use Translation qw(T TF);
use Network;
use Network::UOKMark;

sub new {
	my ($class) = @_;
	return $class->SUPER::new(@_);
}

# What our map-server has a handler for: db/packet_db.txt, packet_ver 22, the lines with a function.
my %supported = map { $_ => 1 } qw(
	0072 007D 007E 0085 0089 008C 0090 0094 0096 0099 009B 009F 00A2 00A7 00A9 00AB 00B2 00B8 00B9
	00BB 00BF 00C1 00C5 00C8 00C9 00CC 00CE 00CF 00D0 00D3 00D5 00D9 00DE 00E0 00E2 00E3 00E4 00E6
	00E8 00EB 00ED 00EF 00F3 00F5 00F7 00F9 00FC 00FF 0100 0102 0103 0108 0112 0113 0116 0118 011B
	011D 0126 0127 0128 0129 012A 012E 0130 0134 013F 0140 0143 0146 0149 014D 014F 0151 0153 0155
	0159 015B 015D 0161 0165 0168 016B 016E 0170 0172 0178 017A 017C 017E 0180 0183 018A 018E 0190
	0193 0197 019C 019D 019F 01A1 01A5 01A7 01A9 01AE 01AF 01B2 01BB 01BD 01CE 01D5 01DF 01E7 01E8
	01ED 01F9 01FD 0202 0203 0208 0217 0218 0222 0225 022D 0231 0232 0233 0234 0237 023B 0254 0292
	029F 02BA 02C4 02C7
);

# On a packet it does not know the map-server throws away everything it has received and not yet
# read, that is the commands sent after it too; a known one without a handler does nothing.
sub sendToServer {
	my ($self, $msg) = @_;
	my $switch = sprintf('%04X', unpack('v', $msg));
	if (!$supported{$switch} && $self->{net}->getState() == Network::IN_GAME) {
		warning TF("The server does not support this action (packet %s), nothing was sent.\n", $switch);
		return;
	}
	$self->SUPER::sendToServer($msg);
}

# 0x00a2,15,solvecharname,11
sub sendGetCharacterName {
	my ($self, $ID) = @_;
	$self->sendToServer(pack('v x9 a4', 0x00A2, $ID));
	debug "Sent get character name: ID - ".getHex($ID)."\n", "sendPacket", 2;
}

sub sendMove {
	my $self = shift;
	my $x = int scalar shift;
	my $y = int scalar shift;
	my $msg = pack("C*", 0xA7, 0x00, 0x00, 0x00) . getCoordString($x, $y);
	$self->sendToServer($msg);
	debug "Sent move to: $x, $y\n", "sendPacket", 2;
}

# 0x0190,19,actionrequest,5:18
sub sendAction { # flag: 0 attack (once), 7 attack (continuous), 2 sit, 3 stand
	my ($self, $monID, $flag) = @_;

	my %args;
	$args{monID} = $monID;
	$args{flag} = $flag;
	# eventually we'll trow this hooking out so...
	Plugins::callHook('packet_pre/sendAttack', \%args) if ($flag == 0 || $flag == 7);
	Plugins::callHook('packet_pre/sendSit', \%args) if ($flag == 2 || $flag == 3);
	if ($args{return}) {
		$self->sendToServer($args{msg});
		return;
	}

	my $msg = pack('v x3 a4 x9 C', 0x0190, $monID, $flag);
	$self->sendToServer($msg);
	debug "Sent Action: " .$flag. " on: " .getHex($monID)."\n", "sendPacket", 2;
}

=pod
sub sendAttack {
	my ($self, $monID, $flag) = @_;
	my $msg;

	my %args;
	$args{monID} = $monID;
	$args{flag} = $flag;
	Plugins::callHook('packet_pre/sendAttack', \%args);
	if ($args{return}) {
		$self->sendToServer($args{msg});
		return;
	}
	
	$msg = pack("C*", 0x90, 0x01, 0x00, 0x00, 0x00) . 
		$monID . pack("C*",0x00, 0x00, 0x00, 0x00, 0x37, 0x66, 0x61, 0x32, 0x00, $flag);
	$self->sendToServer($msg);
	debug "Sent attack: ".getHex($monID)."\n", "sendPacket", 2;
}

sub sendStand {
	my $self = shift;
	my $msg;

	my %args;
	$args{flag} = 3;
	Plugins::callHook('packet_pre/sendStand', \%args);
	if ($args{return}) {
		$self->sendToServer($args{msg});
		return;
	}
	
	$msg = pack("C2 x16 C1", 0x90, 0x01, 0x03);
	$self->sendToServer($msg);
	debug "Standing\n", "sendPacket", 2;
}

sub sendSit {
	my $self = shift;
	my $msg;

	my %args;
	$args{flag} = 2;
	Plugins::callHook('packet_pre/sendSit', \%args);
	if ($args{return}) {
		$self->sendToServer($args{msg});
		return;
	}
	
	$msg = pack("C2 x16 C1", 0x90, 0x01, 0x02);
	$self->sendToServer($msg);
	debug "Sitting\n", "sendPacket", 2;
}
=cut

sub sendSkillUse {
	my ($self, $ID, $lv, $targetID) = @_;
	my $msg;

	my %args;
	$args{ID} = $ID;
	$args{lv} = $lv;
	$args{targetID} = $targetID;
	Plugins::callHook('packet_pre/sendSkillUse', \%args);
	if ($args{return}) {
		$self->sendToServer($args{msg});
		return;
	}

	$msg = pack("v1 x4 v1 x2 v1 x9", 0x72, $lv, $ID) . $targetID;
	$self->sendToServer($msg);
	debug "Skill Use: $ID\n", "sendPacket", 2;
}

sub sendChat {
	my ($self, $message) = @_;
	$message = "|00$message" if $masterServer->{chatLangCode};

	my ($data, $charName); # Type: Bytes
	$message = stringToBytes($message); # Type: Bytes
	$charName = stringToBytes($char->{name});

	$data = pack("C*", 0xf3, 0x00) .
		pack("v*", length($charName) + length($message) + 8) .
		$charName . " : " . $message . chr(0);
	$self->sendToServer($data);
}


sub sendDrop {
	my ($self, $index, $amount) = @_;
	my $msg = pack("C*", 0x16, 0x01, 0x35, 0x34, 0x33) .
		pack("v*", $index) .
		pack("C*", 0x61) .
		pack("v*", $amount);
	$self->sendToServer($msg);
	debug "Sent drop: $index x $amount\n", "sendPacket", 2;
}

sub sendGetPlayerInfo {
	my ($self, $ID) = @_;
	my $msg = pack("v1 x5", 0x8c) . $ID;
	$self->sendToServer($msg);
	debug "Sent get player info: ID - ".getHex($ID)."\n", "sendPacket", 2;
}

sub sendItemUse {
	my ($self, $ID, $targetID) = @_;
	my $msg = pack("C*", 0x9f, 0x00, 0x61, 0x62) .
		pack("v*", $ID) .
		pack("C*", 0x34, 0x35, 0x32, 0x61) .
		$targetID;
	$self->sendToServer($msg);
	debug "Item Use: $ID\n", "sendPacket", 2;
}

sub sendLook {
	my ($self, $body, $head) = @_;
	my $msg = pack("v1 x5 C1 x2 C1", 0x85, $head, $body);
	$self->sendToServer($msg);
	debug "Sent look: $body $head\n", "sendPacket", 2;
	$char->{look}{head} = $head;
	$char->{look}{body} = $body;
}

sub sendMapLogin {
	my ($self, $accountID, $charID, $sessionID, $sex) = @_;
	my $msg;

	$sex = 0 if ($sex > 1 || $sex < 0); # Sex can only be 0 (female) or 1 (male)
	# uaRO: the padding carries uOK210's mark and language (Network::UOKMark)
	my ($rev, $lang, $mark) = Network::UOKMark::mapLoginFields(Network::UOKMark::currentLocale($sys{locale}));
	$msg = pack("C*", 0x9b, 0) . $rev .
		$accountID .
		$lang .
		$charID .
		$mark .
		$sessionID .
		pack("V", getTickCount()) .
		pack("C*", $sex);
	$self->sendToServer($msg);
}

sub sendSkillUseLoc {
	my ($self, $ID, $lv, $x, $y) = @_;
	my $msg = pack("C2 x3 v1 x2 v1 x1 v1 x6 v1", 0x13, 0x01, $lv, $ID, $x, $y);
	$self->sendToServer($msg);
	debug "Skill Use on Location: $ID, ($x, $y)\n", "sendPacket", 2;
}

sub sendStorageAdd {
	my ($self, $index, $amount) = @_;
	my $msg = pack("v1 x5 v1 x1 V1", 0x94, $index, $amount);
	$self->sendToServer($msg);
	debug "Sent Storage Add: $index x $amount\n", "sendPacket", 2;
}

sub sendStorageClose {
	my ($self) = @_;
	my $msg = pack("C*", 0x93, 0x01);
	$self->sendToServer($msg);
	debug "Sent Storage Done\n", "sendPacket", 2;
}

sub sendStorageGet {
	my ($self, $index, $amount) = @_;
	my $msg = pack("v1 x12 v1 x2 V1", 0xf7, $index, $amount);
	$self->sendToServer($msg);
	debug "Sent Storage Get: $index x $amount\n", "sendPacket", 2;
}

sub sendSync {
	my ($self, $initialSync) = @_;
	my $msg;
	# XKore mode 1 lets the client take care of syncing.
	return if ($self->{net}->version == 1);

	$syncSync = pack("V", getTickCount());
	$msg = pack("C*", 0x89, 0x00, 0x00, 0x00);
	$msg .= $syncSync;
	$self->sendToServer($msg);
	debug "Sent Sync\n", "sendPacket", 2;
}

sub sendTake {
	my ($self, $itemID) = @_;
	my $msg = pack("v1 x2", 0xf5) . $itemID;
	$self->sendToServer($msg);
	debug "Sent take\n", "sendPacket", 2;
}

sub sendHomunculusMove {
	my $self = shift;
	my $homunID = shift;
	my $x = int scalar shift;
	my $y = int scalar shift;
	my $msg = pack("C*", 0x32, 0x02) . $homunID . getCoordString($x, $y, 1);
	$self->sendToServer($msg);
	debug "Sent Homunculus move to: $x, $y\n", "sendPacket", 2;
}

1;
