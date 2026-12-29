#!/usr/bin/perl
# Start promptwatch as a terminal service does, for scripts/guest/promptwatch.sh: in a
# session of its own, without a terminal or HOME, with two variables, and with a pipe as
# its output. LabHost starts this, so promptwatch has no permission at all.
#
# Usage: start-watch.pl DIR PROGRAM [ARGUMENT...]
#
#   DIR/pid      its PID, which is also its process group
#   DIR/events   the lines it writes, as they come
#   DIR/times    for each line, when it came, in seconds since 1970
#   DIR/errors   its stderr
#   DIR/exit     its exit code, or 128 and the signal's number
#
# USR1 closes the pipe while promptwatch runs.

use strict;
use warnings;
use IO::Handle;
use POSIX qw(setsid);
use Time::HiRes qw(time);

chomp(my $vm = `/usr/sbin/sysctl -n kern.hv_vmm_present`);
die "For the tests in a VM only.\n" unless $vm eq '1';
my $dir = shift;

sub put {
    my ($name, $text) = @_;
    open my $file, '>', "$dir/$name.new" or die;
    print $file "$text\n";
    close $file;
    rename "$dir/$name.new", "$dir/$name" or die;
}

pipe my $reader, my $writer or die;
my $pid = fork // die;
if (!$pid) {
    setsid() != -1 or die;
    open STDIN, '<', '/dev/null' or die;
    open STDOUT, '>&', $writer or die;
    open STDERR, '>', "$dir/errors" or die;
    %ENV = (PATH => '/usr/bin:/bin:/usr/sbin:/sbin', LC_ALL => 'C');
    exec { $ARGV[0] } @ARGV or die;
}
close $writer;
put('pid', $pid);
open my $events, '>>', "$dir/events" or die;
open my $times, '>>', "$dir/times" or die;
$_->autoflush for $events, $times;
my $is_closed = 0;
$SIG{USR1} = sub { $is_closed = 1; close $reader };
my $rest = '';
until ($is_closed) {
    my $count = sysread $reader, $rest, 65536, length $rest;
    next if !defined $count && $!{EINTR};
    last unless $count;
    while ($rest =~ s/^(.*\n)//) {
        print $times time(), "\n";
        print $events $1;
    }
}
1 while waitpid($pid, 0) == -1 && $!{EINTR};
put('exit', $? & 127 ? 128 + ($? & 127) : $? >> 8);
