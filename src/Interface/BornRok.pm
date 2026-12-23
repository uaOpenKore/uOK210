#########################################################################
#  OpenKore - User interface system
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
#########################################################################
##
# MODULE DESCRIPTION: The bot window of the BornRok client
#
# For a bot that BornRok starts itself. What the bot says goes to standard
# output, one line each: type, tab, domain, tab, text (UTF-8). BornRok shows
# it in the log of its bot window. Commands typed there arrive over bProxy
# (Network::BProxy, frame 'C') through queueInput(): nothing is read from
# standard input, which cannot be polled on Windows.

package Interface::BornRok;

use strict;
use Interface;
use base qw(Interface);
use I18N qw(stringToUTF8);

sub new {
	my ($class) = @_;
	binmode STDOUT;
	my $old = select(STDOUT);
	$| = 1;
	select($old);
	return bless { queue => [], line => '' }, $class;
}

##
# void $interface->queueInput(String line)
#
# A command from the window of BornRok.
sub queueInput {
	my ($self, $line) = @_;
	push @{$self->{queue}}, $line;
}

# With a negative timeout somebody waits for an answer: there is nobody to
# give one, the question is taken as cancelled.
sub getInput {
	my ($self, $timeout) = @_;
	return undef if ($timeout < 0);
	return shift @{$self->{queue}};
}

sub writeOutput {
	my ($self, $type, $message, $domain) = @_;
	$message = stringToUTF8($message);
	$message =~ s/\r//g;
	$message =~ s/\t/ /g;
	$domain = '' if (!defined $domain);
	my @lines = split /\n/, $message, -1;
	my $rest = pop @lines;
	foreach my $line (@lines) {
		# The end of a line that began with another message keeps its beginning
		print STDOUT "$type\t$domain\t$self->{line}$line\n";
		$self->{line} = '';
	}
	$self->{line} .= $rest if (defined $rest);
}

sub errorDialog {
	my ($self, $message) = @_;
	$self->writeOutput('error', "$message\n", 'error');
}

sub title {
	my ($self, $title) = @_;
	$self->{title} = $title if (defined $title);
	return $self->{title};
}

1;
