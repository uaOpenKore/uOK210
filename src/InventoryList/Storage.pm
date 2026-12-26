package InventoryList::Storage;

use strict;
use Globals;
use InventoryList;
use base qw(InventoryList);

sub new {
	my ($class) = @_;
	my $self = $class->SUPER::new;
	$self->{openedThisSession} = 0;
	$self->{opened} = 0;
	$self->{items} = 0;
	$self->{items_max} = 0;
	$self->{listing} = 0;
	$self->{auto} = 0;
	$self->{closeTries} = 0;
	return $self;
}

sub wasOpenedThisSession {
	my ($self) = @_;
	return $self->{openedThisSession} == 1;
}

##
# boolean $Storage->lacks(name)
#
# Whether there is no point in opening the storage for an item: it was not there the last
# time, and that was not long ago. Somebody else may put it into a guild storage meanwhile,
# so after a while (timeout ai_getAuto_recheck) it is worth looking again.
sub lacks {
	my ($self, $name) = @_;
	return 0 if !$self->wasOpenedThisSession() || $self->getByName($name);
	return 1 if $self->isReady();
	my $wait = $timeout{ai_getAuto_recheck}{timeout};
	$wait = 1800 if !defined $wait || $wait eq '';
	return time - $self->{openedAt} < $wait;
}

sub isReady {
	my ($self) = @_;
	return $self->{opened} == 1;
}

##
# void $Storage->beginList()
#
# Called for every packet with a list of items. The server sends the whole contents (in
# one or several packets) each time a storage is opened, and only then storage_opened.
# What we remember may be out of date (a guild storage is changed by other players) or
# belong to another storage (own/guild), so the first packet of a list replaces it.
sub beginList {
	my ($self) = @_;
	return if $self->{listing};
	$self->clear();
	$self->{listing} = 1;
}

sub open {
	my ($self, $args) = @_;
	# There are no list packets for an empty storage.
	$self->clear() if (!$self->{listing} && !$self->{opened}) || $args->{items} == 0;
	$self->{listing} = 0;
	$self->{items} = $args->{items};
	$self->{items_max} = $args->{items_max};
	if (!$self->{opened}) {
		$self->{opened} = 1;
		$self->{openedThisSession} = 1;
		$self->{openedAt} = time;
		$self->{auto} = defined $self->{requested} && time - $self->{requested} < 60;
		$self->{closeTries} = 0;
		Plugins::callHook('packet_storage_open');
	}
}

sub close {
	my ($self) = @_;
	$self->{opened} = 0;
	$self->{listing} = 0;
	$self->{auto} = 0;
	delete $self->{requested};
}

##
# void $Storage->requestedByAI()
#
# storageAuto asks for the storage: what opens now is for it to close, not for the player.
sub requestedByAI {
	my ($self) = @_;
	$self->{requested} = time;
	$self->{auto} = 1 if $self->{opened};
}

sub openedByAI {
	my ($self) = @_;
	return $self->{opened} && $self->{auto};
}

##
# int $Storage->closeTry()
#
# To be called while the storage has to be closed and the server has not confirmed it yet.
# Returns the number of the attempt when it is time to send the command (again), otherwise 0.
sub closeTry {
	my ($self) = @_;
	return 0 if $self->{closeTries} && time - $self->{closeTime} < 2;
	$self->{closeTime} = time;
	return ++$self->{closeTries};
}

sub isFull {
	my ($self) = @_;
	return $self->{items} >= $self->{items_max};
}

sub items {
	my ($self) = @_;
	return $self->{items};
}

sub items_max {
	my ($self) = @_;
	return $self->{items_max};
}

1;
