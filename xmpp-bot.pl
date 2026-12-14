#!/usr/bin/perl

use strict;
use warnings;
use utf8;

use AnyEvent;
use AnyEvent::XMPP::Client;
use AnyEvent::XMPP::IM::Message;
use AnyEvent::XMPP::Ext::VCard;
use AnyEvent::XMPP::Ext::Disco;
use AnyEvent::XMPP::Ext::MUC;
use WWW::Wikipedia;

my $uname    = $ENV{XMPP_USERNAME} // 'xmppbot';
my $password = $ENV{XMPP_PASSWORD} // 'botpass123!';
my $server   = $ENV{XMPP_SERVER}   // 'xmpp.earth';
my $room     = $ENV{XMPP_ROOM}     // 'xmppbot';
my $nickname = $ENV{XMPP_NICKNAME} // 'xmppbot';

die "Set XMPP_USERNAME, XMPP_PASSWORD, XMPP_SERVER, and XMPP_ROOM\n"
    unless $uname && $password && $server && $room;

my $wiki  = WWW::Wikipedia->new;
my $vcard = AnyEvent::XMPP::Ext::VCard->new;
my $cond  = AnyEvent->condvar;

my $client = AnyEvent::XMPP::Client->new(debug => 0);
my $connection = AnyEvent::XMPP::Connection->new;

my $disco = AnyEvent::XMPP::Ext::Disco->new;
my $muc   = AnyEvent::XMPP::Ext::MUC->new(disco => $disco);

$connection->add_extension($disco);
$connection->add_extension($muc);

$client->add_account($uname, $password, $server);

$connection->reg_cb(
    stream_ready => sub {
        $vcard->hook_on($connection);
    },
);

$client->reg_cb(
    session_ready => sub {
        my ($xmpp, $account) = @_;

        print "Session ready!\n";
        $xmpp->set_presence('available', 'Perlbotics', 10);
    },

    disconnect => sub {
        my ($xmpp, $account, $host, $port, $reason) = @_;

        $host   = 'unknown' unless defined $host;
        $port   = 'unknown' unless defined $port;
        $reason = 'unknown' unless defined $reason;

        print "Disconnected ($host:$port): $reason\n";
    },

    error => sub {
        my ($xmpp, $account, $error) = @_;

        my $message = eval { $error->string };
        $message = 'unknown XMPP error' unless defined $message;

        print "ERROR: $message\n";
    },

    message => sub {
        my ($xmpp, $account, $message) = @_;

        my $body = $message->body;
        $body = '' unless defined $body;

        my $jid = $message->from;
        my ($user) = split /[.\@]/, $jid;

        $user = 'someone' unless defined $user && $user ne '';

        if ($body =~ /^\s*$/) {
            print "$user is typing\n";
            return;
        }

        my $reply = sentm($body, $user);

        if (defined $reply) {
            my $response = $message->make_reply;
            $response->add_body($reply);
            $response->send;
        }

        print "$user says: $body\n";
    },
);

$disco->enable_feature($vcard->disco_feature);

$muc->join_room($connection, $room, $nickname, '');

sub sentm {
    my ($msg, $user) = @_;

    if ($msg =~ /^\.stats\s*$/i) {
        my $output = run_command('neofetch');
        return length $output
            ? $output
            : 'Failed to get stats report :(';
    }

    if ($msg =~ /^\.sysinfo\s*$/i) {
        my $output = run_command('perl', 'sysinfo.pl');
        return length $output
            ? $output
            : 'Failed to run sysinfo';
    }

    if ($msg =~ /^\.sys\s*$/i) {
        return run_command('inxi');
    }

    if ($msg =~ /^\.uptime\s*$/i) {
        return run_command('uptime');
    }

    if ($msg =~ /^\.uname\s*$/i) {
        return run_command('uname', '-a');
    }

    if ($msg =~ /^\.date\s*$/i) {
        return run_command('date');
    }

    if ($msg =~ /^\.muc\s+(.+)$/i) {
        my $mucroom = $1;

        $mucroom =~ s/^\s+|\s+$//g;
        return "Invalid room" unless length $mucroom;

        my $result = $muc->join_room(
            $connection,
            $mucroom,
            $nickname,
            '',
        );

        return defined $result
            ? $result
            : "Joined $mucroom";
    }

    if ($msg =~ /^\.g\s+(.+)$/i) {
        my $query = $1;
        $query =~ s/^\s+|\s+$//g;

        print "Searching for \"$query\"\n";
        return run_command('googler', $query);
    }

    if ($msg =~ /^\.w\s+(.+)$/i) {
        my $query = $1;
        print "Wiki search: \"$query\"\n";
        return wiki_query($query);
    }

    if ($msg =~ /^\.online(?:\s+(.+))?\s*$/i) {
        my $status = defined $1 ? $1 : 'available';

        $status =~ s/^\s+|\s+$//g;
        $status = 'available' unless length $status;

        $client->set_presence('available', $status, 1);
        return "Set online status: $status";
    }

    if ($msg =~ /^\.status(?:\s+(.+))?\s*$/i) {
        my $status = defined $1 ? $1 : '';

        $status =~ s/^\s+|\s+$//g;

        $client->set_presence('available', $status, 1);
        return "Set status: $status";
    }

    if ($msg =~ /\b(?:how\s+are\s+you\?|hi|hey|hello)\b/i) {
        return "$user, $msg";
    }

    if ($msg =~ /\b(?:what|wat)\b|\?/i) {
        return "Yeah, sure. $msg $user?";
    }

    if ($msg =~ /\b(?:why|when)\b/i) {
        return "$msg what? $user.. :)";
    }

    if ($msg =~ /\b(?:okay|ok)\b/i) {
        return "That's $msg $user";
    }

    if ($msg =~ /\b(?:bitch|fuck|shit|cunt|fag|slut|ass|bastard|nigga|nigger|jew)\b/i) {
        return "$user, what the $msg is your problem?";
    }

    return "$user says: $msg";
}

sub run_command {
    my (@command) = @_;

    open my $handle, '-|', @command
        or return "Failed to run command: $!";

    local $/;
    my $output = <$handle>;
    close $handle;

    return defined $output ? $output : '';
}

sub wiki_query {
    my ($query) = @_;

    $query =~ s/^\s+|\s+$//g;
    return "No query supplied" unless length $query;

    $wiki->clean_html(1);

    my $result = eval {
        $wiki->search($query);
    };

    if ($@) {
        my $error = $@;
        chomp $error;
        return "Wikipedia search failed: $error";
    }

    if ($result) {
        my $text = eval {
            $result->text;
        };

        if ($@) {
            my $error = $@;
            chomp $error;
            return "Wikipedia search failed: $error";
        }

        return $text;
    }

    return "Can't find results for: \"$query\"";
}

$client->start;
$cond->wait;