#!/usr/bin/perl
# Take everything personal out of a recorded sample, from stdin to stdout.
#
#   sanitize-sample.pl windows   the output of `windows --json`
#   sanitize-sample.pl log       lines of `log show --style compact`
#
# Runs where the sample was recorded, because it asks that Mac for the names and
# addresses to look for. The windows keep the exact text format of the tool.
# Placeholders: /HOME, /TMP, USER, FULL-NAME, HOST and ADDRESS. If one of the
# names is still there afterwards, it prints nothing and exits 1.

use strict;
use warnings;
use utf8;
use open qw(:std :encoding(UTF-8));

sub ask {
    open(my $out, '-|', @_) or return '';
    my $text = do { local $/; <$out> } // '';
    close $out;
    $text =~ s/^\s+|\s+$//g;
    return $text;
}

my $mode = shift // '';
$mode eq 'windows' || $mode eq 'log' or die "Usage: sanitize-sample.pl windows|log\n";
local $/;
my $text = <STDIN> // '';

if ($mode eq 'windows') {
    # Only windows of macOS and of the test programs. Another program in the
    # image has nothing to do with prompts, and Safari's title is a web page.
    my @kept;
    for my $window ($text =~ /^  \{\n.*?^  \}/msg) {
        my ($bundle) = $window =~ /"bundleID" : "(.*)"/;
        my ($app) = $window =~ /"appName" : "(.*)"/;
        next unless $bundle =~ /^com\.apple\.(?!Safari)/ || $bundle =~ /^co\.sstools\./
            || $bundle eq '<none>' && $app =~ /^(Window Server|osascript)$/;
        # Titles of system windows are fixed words. Any other can be a file or a page.
        $window =~ s/("title" : ").*(",?)$/$1$2/m
            unless $app =~ /^(Window\ Server|Dock|Control\ Center|Notification\ Center|Wallpaper|loginwindow
                |UserNotificationCenter|SecurityAgent|CoreServicesUIAgent|universalAccessAuthWarn)$/x;
        push @kept, $window;
    }
    $text = "[\n" . join(",\n", @kept) . "\n]\n";
}

my $user = ask('id', '-un');
my @names = grep { length } ask('id', '-F');
my @hosts = grep { length } ask('hostname'), ask('hostname', '-s'),
    map { ask('scutil', '--get', $_) } qw(ComputerName LocalHostName);

my $slash = qr{\\?/};    # JSON may write a slash as \/
$text =~ s{(?:${slash}private)?${slash}var${slash}folders$slash\w+$slash\w+$slash\w}{/TMP}g;
$text =~ s{(?:${slash}System${slash}Volumes${slash}Data)?${slash}Users$slash(?!Shared)[^/\\\s"',]+}{/HOME}g;
$text =~ s/\Q$_\E/FULL-NAME/g for sort { length $b <=> length $a } @names;
$text =~ s/\Q$_\E/HOST/gi for sort { length $b <=> length $a } @hosts;
# The image's user is called "admin", which is also a group and the end of
# "system.privilege.admin". So look at what comes before or after the word.
$text =~ s/(?<![\w.-])\Q$user\E(?= \(\d+\))/USER/g;
$text =~ s/\b((?:user|owner|account|uname)[ =:'"]+)\Q$user\E\b/$1USER/gi;
$text =~ s/\b\d{1,3}(?:\.\d{1,3}){3}\b/ADDRESS/g;
$text =~ s/\b(?:[0-9a-f]{1,4}:){3,7}:?[0-9a-f]{0,4}\b/ADDRESS/gi;
$text =~ s/\b[0-9a-f]{1,4}(?::[0-9a-f]{1,4})*::[0-9a-f:]*/ADDRESS/gi;
$text =~ s/[\w.+-]+\@[\w-]+\.[\w.-]+/ADDRESS/g;

for my $name (@names, @hosts, '/Users/', '/var/folders/', $user eq 'admin' ? () : $user) {
    die "A name is still in the sample\n" if index(lc $text, lc $name) >= 0;
}
print $text;
