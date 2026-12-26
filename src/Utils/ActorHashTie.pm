package Tie::ActorHash;
use strict;
use Carp::Assert;

# from Tie::ExtraHash
sub TIEHASH  { my $p = shift; bless [{}, @_], $p }
#sub STORE    { $_[0][0]{$_[1]} = $_[2] }
sub FETCH    {
	my $value = $_[0][0]{$_[1]};
	return $value if defined $value;
	# The second half of an autovivification, see STORE.
	my $stray = $_[0][1] or return;
	undef $_[0][1];
	return $stray->[0] eq $_[1] ? $stray->[1] : undef;
}
sub FIRSTKEY { my $a = scalar keys %{$_[0][0]}; each %{$_[0][0]} }
sub NEXTKEY  { each %{$_[0][0]} }
sub EXISTS   { exists $_[0][0]->{$_[1]} }
sub DELETE   { delete $_[0][0]->{$_[1]} }
sub CLEAR    { %{$_[0][0]} = () }
sub SCALAR   { scalar %{$_[0][0]} }

sub STORE {
	my ($hashref, $key, $value) = ($_[0][0], @_[1, 2]);
	
	# Reading $monsters{$ID}{name} for an unknown ID makes Perl store an empty hash
	# here and fetch it back at once. Developers get an error; players must not lose
	# the bot over it, so the hash is handed back that one time and never kept.
	if (!DEBUG && !UNIVERSAL::isa($value, 'Actor')) {
		$_[0][1] = ref $value ? [$key, $value] : undef;
		return;
	}

	die "Attempt to STORE non Actor reference to the hash of actors\n"
	. "Key:\n"
	. (unpack 'H*', $key) . "\n"
	. "Value:\n"
	. Data::Dumper::Dumper($value) . "\n"
	unless $value && UNIVERSAL::isa($value, 'Actor');
	
	$hashref->{$key} = $value;
}

1;
