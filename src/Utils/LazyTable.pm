#########################################################################
#  OpenKore - a table file that is read when it is first needed
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#########################################################################
##
# MODULE DESCRIPTION: Hash that fills itself on first use
#
# The descriptions of items and skills are by far the slowest tables to parse
# and only the "desc" commands show them.
#
# <pre class="example">
# Settings::addTableFile('itemsdescriptions.txt',
#     loader => [Utils::LazyTable::loader(\&parseRODescLUT), \%itemsDesc_lut]);
# </pre>
package Utils::LazyTable;

use strict;

##
# Code Utils::LazyTable::loader(Code parser)
#
# A loader for Settings::addTableFile() that puts off parser(file, r_hash)
# until somebody looks into the hash.
sub loader {
	my ($parser) = @_;
	return sub {
		my ($file, $r_hash) = @_;
		untie %{$r_hash};
		%{$r_hash} = ();
		tie %{$r_hash}, __PACKAGE__, $parser, $file;
		return 1;
	};
}

sub TIEHASH {
	my ($class, $parser, $file) = @_;
	return bless { parser => $parser, file => $file }, $class;
}

sub _load {
	my ($self) = @_;
	if (!$self->{data}) {
		my %data;
		$self->{parser}->($self->{file}, \%data);
		$self->{data} = \%data;
	}
	return $self->{data};
}

sub FETCH    { $_[0]->_load->{$_[1]} }
sub STORE    { $_[0]->_load->{$_[1]} = $_[2] }
sub EXISTS   { exists $_[0]->_load->{$_[1]} }
sub DELETE   { delete $_[0]->_load->{$_[1]} }
sub CLEAR    { $_[0]->{data} = {} }
sub FIRSTKEY { my $data = $_[0]->_load; keys %{$data}; each %{$data} }
sub NEXTKEY  { each %{$_[0]->{data}} }
sub SCALAR   { scalar %{$_[0]->_load} }

1;
