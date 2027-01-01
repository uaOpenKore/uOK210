#########################################################################
#  OpenKore - uaRO map login mark
#
#  This software is open source, licensed under the GNU General Public
#  License, version 2.
#  See http://www.gnu.org/licenses/gpl.html for the full license.
########################################################################
##
# MODULE DESCRIPTION: uaRO map login mark
#
# The 26-byte map login (0x9b, serverType 8) has padding the server never
# reads. Like BornRok ("BRK"), uOK210 marks it so the uaRO server knows the
# client and its language:
# - bytes 2-3: REVISION of this mark (the original client sends 39 33);
#   from 2 on the server tells us the element marks of monsters (7B03);
# - byte 8: the language, a 1-based index into the fixed list shared with
#   BornRok and the server (0x65, the original padding, when unknown);
# - bytes 13-16: "UOK" + a capability byte: bit 0 = show it the Renewal NPCs
#   (it draws nothing, so it can work with them), bit 1 = byte 8 is the language.
# Other servers ignore the padding.
package Network::UOKMark;

use strict;

use constant REVISION => 2;

# Fixed, append-only: BornRok net::clientLangIndex and the server's
# F_ClientLangName use the same order.
our @LANGS = qw(en uk ru ar cs da de el es fi fr he hi hu id it ja ko nb nl pl pt ro sk sr sv th tr vi zh zh_TW
	be bg mk ms fil sw uz hr fa);

##
# int Network::UOKMark::langIndex(String locale)
# Returns: the 1-based index of the locale's language in @LANGS, or 0.
#
# Accepts OpenKore locale names and the OS forms: "ru", "uk_UA.UTF-8", "zh_TW".
sub langIndex {
	my ($locale) = @_;
	return 0 if (!defined $locale);
	$locale =~ s/[.@].*//;
	$locale = lc $locale;
	my $lang;
	if ($locale =~ /^zh[_-](tw|hk|mo|hant)/) {
		$lang = 'zh_TW';
	} else {
		($lang) = $locale =~ /^([a-z]+)/;
		return 0 if (!defined $lang);
		$lang = 'nb' if ($lang eq 'no' || $lang eq 'nn');
		$lang = 'fil' if ($lang eq 'tl');
	}
	for (my $i = 0; $i < @LANGS; $i++) {
		return $i + 1 if ($LANGS[$i] eq $lang);
	}
	return 0;
}

##
# String Network::UOKMark::currentLocale(String requested)
# Returns: the locale OpenKore runs in: sys.txt's "locale" if set, else the
# environment like Translation.pm does (LC_ALL, LC_MESSAGES, LANG, the Windows
# language).
sub currentLocale {
	my ($requested) = @_;
	return $requested if (defined $requested && $requested ne '');
	foreach my $var (qw(LC_ALL LC_MESSAGES LANG)) {
		return $ENV{$var} if (defined $ENV{$var} && $ENV{$var} ne '');
	}
	if ($^O eq 'MSWin32') {
		my $name = eval { require Utils::Win32; Utils::Win32::getLanguageName() };
		return $name if (defined $name);
	}
	return '';
}

##
# (String, String, String) Network::UOKMark::mapLoginFields(String locale)
# Returns: the bytes for positions 2-3, 8 and 13-16 of the map login.
sub mapLoginFields {
	my ($locale) = @_;
	my $lang = langIndex($locale);
	return (pack('v', REVISION), pack('C', $lang ? $lang : 0x65), "UOK" . pack('C', 1 | ($lang ? 2 : 0)));
}

1;
