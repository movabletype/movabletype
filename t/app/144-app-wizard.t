use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";    # t/lib
use Test::More;
use MT::Test::Env;
our $test_env;

BEGIN {
    $test_env = MT::Test::Env->new(StaticWebPath => undef);
    $ENV{MT_CONFIG} = $test_env->config_file;
}

use MT::Test;
use MT::Test::Wizard;
use MT::Test::App;
use MT::App::Wizard;
use File::Copy qw/cp/;
use Path::Tiny;
use Test::MockModule;
use utf8;

subtest 'Wizard CGI base URL' => sub {
    local $ENV{SERVER_NAME} = 'example.test';
    local $ENV{SCRIPT_NAME} = '/internal/mt-wizard.cgi';

    for my $ext (qw(cgi fcgi pl fpl)) {
        for my $suffix ('', '?lang=en', '/extra', '/extra?lang=en') {
            local $ENV{REQUEST_URI} = "/public/mt/mt-wizard.$ext$suffix";
            is(MT::App::Wizard->cgipath, 'http://example.test/public/mt/', $ENV{REQUEST_URI});
        }
    }

    local $ENV{REQUEST_URI};
    is(MT::App::Wizard->cgipath, 'http://example.test/internal/', 'falls back to SCRIPT_NAME');
};

subtest 'Static path validation on the initial Wizard screen' => sub {
    local $ENV{MT_TEST_RUN_APP_AS_CGI} = 0;
    local $ENV{REQUEST_URI} = '/cgi-bin/mt-wizard.cgi/extra?lang=en';
    my $app = MT::Test::App->new('MT::App::Wizard');
    my @requests;
    my $mock_ua = Test::MockModule->new('LWP::UserAgent');
    $mock_ua->mock(request => sub {
        my ($ua, $request) = @_;
        push @requests, [$request->method, $request->uri->path];
        return HTTP::Response->new(404);
    });

    my $configured = 0;
    no warnings 'redefine';
    local *MT::App::Wizard::is_config_exists = sub { $configured };
    $app->get_ok;
    is $app->page_title, 'Welcome to Movable Type';
    is_deeply \@requests, [['GET', '/cgi-bin/mt-static/mt.js']];

    @requests = ();
    {
        local $] = 5.014000;
        $app->get_ok;
        $app->content_like(qr/Please upgrade to at least Perl/);
        is_deeply \@requests, [];
    }

    my $deps = Test::MockModule->new('MT::Util::Dependencies');
    $deps->mock(lacks_core_modules => sub { 1 });
    $app->get_ok;
    $app->content_like(qr/does not have some of the core modules/);
    is_deeply \@requests, [];

    $configured = 1;
    $app->get_ok;
    is $app->page_title, 'Configuration File Exists';
    is_deeply \@requests, [];
};

subtest 'MT::App::Wizard behavior when mt-config.cgi exists' => sub {
    my $app      = MT::Test::App->new(app_class => 'MT::App::Wizard', no_redirect => 1);
    my $home_cfg = File::Spec->catfile($ENV{MT_HOME}, 'mt-config.cgi');
    my $remove;
    if (!-e $home_cfg) {
        cp($test_env->config_file => $home_cfg) or die $!;
        $remove = 1;
    }

    my $res = $app->get_ok({
        __mode => 'retry',
        step   => 'configure',
    });

    my $cfg = File::Spec->catfile($app->_app->{mt_dir}, 'mt-config.cgi');
    ok -f $cfg, "mt-config.cgi exists: $cfg";
    if ($ENV{MT_TEST_RUN_APP_AS_CGI}) {
        like $app->last_location => qr/mt-upgrade\.cgi/, "redirected to mt-upgrade";
        is $app->last_location->query_param('__mode') => 'install', "and the mode is install";
    } else {
        my $title = $app->page_title;
        is($title => "Configuration File Exists", 'Title is "Configuration File Exists"');
        isnt($title => "Database Configuration", 'Title is not "Database Configuration"');
    }

    subtest 'Direct run_step requests show the configuration notice' => sub {
        local $ENV{MT_TEST_RUN_APP_AS_CGI} = 0;
        my $app = MT::Test::App->new('MT::App::Wizard');
        for my $method (qw(get_ok post_ok)) {
            $app->$method({ __mode => 'run_step', step => 'start', next_step => 'start' });
            is $app->_app->mode, 'pre_start', 'dispatches to the initial screen';
            is $app->page_title, 'Configuration File Exists';
        }
    };

    subtest 'Only the manual file confirmation shows the completion screen' => sub {
        local $ENV{MT_TEST_RUN_APP_AS_CGI} = 0;
        my $cfg = Path::Tiny->tempfile;
        $cfg->spew("StaticWebPath /custom-static\n");
        my $wizard = Test::MockModule->new('MT::App::Wizard');
        $wizard->mock(_config_file_path => sub { "$cfg" });
        my $app = MT::Test::App->new('MT::App::Wizard');
        my %confirm = (__mode => 'retry', step => 'seed', manually => 1);

        $app->post_ok({ %confirm, set_static_uri_to => '/form-value/' });
        is $app->page_title, 'Configuration File';
        $app->content_like(qr/You've successfully configured Movable Type/);
        $app->content_like(qr{href="/custom-static/css/chromeless\.css\?});

        $app->get_ok({ %confirm });
        is $app->page_title, 'Configuration File Exists';
    };

    if ($remove && -e $home_cfg) {
        unlink $home_cfg;
    }
};

subtest 'Sendmail path in the wizard' => sub {
    local $ENV{MT_TEST_RUN_APP_AS_CGI} = 0;
    my $guard = MT::Test::Wizard::ConfigGuard->new;
    my $app   = MT::Test::App->new('MT::App::Wizard');
    $app->get_ok({ __mode => 'retry', step => 'optional' });
    my $input = $app->form->find_input('sendmail_path');
    is_deeply [$input->possible_values], ['', qw(/usr/lib/sendmail /usr/sbin/sendmail /usr/ucblib/sendmail)];

    my $path = '/custom/sendmail';
    $app->post_ok({ __mode => 'test', step => 'optional', test => 1, sendmail_path => $path });
    $app->content_like(qr/Invalid parameter\./);

    my $config = $app->_app->serialize_config(sendmail_path => $path);
    $app->post_ok({ __mode => 'retry', step => 'seed', config => $config });
    $app->content_like(qr/Invalid parameter\./);

    test_wizard(
        optional => {
            mail_transfer      => 'sendmail',
            sendmail_path      => '/usr/ucblib/sendmail',
            email_address_main => 'test@localhost.localdomain',
        },
        mt_config => {
            like => ['SendMailPath /usr/ucblib/sendmail'],
        },
    );
};

subtest 'Email addresses in the wizard' => sub {
    local $ENV{MT_TEST_RUN_APP_AS_CGI} = 0;
    my $guard = MT::Test::Wizard::ConfigGuard->new;
    my $app   = MT::Test::App->new('MT::App::Wizard');
    my $mail  = Test::MockModule->new('MT::Util::Mail');
    my @sent;
    $mail->mock(send => sub {
        my ($class, $headers) = @_;
        push @sent, [$headers->{From}, $headers->{To}];
        return 1;
    });

    my %test = (
        __mode             => 'test',
        step               => 'optional',
        test               => 1,
        email_address_main => 'wizard@example.test',
        test_mail_address  => 'user+test@example.test',
    );
    $app->post_ok({ %test, test_mail_address => "user\@example.test\n" });
    $app->content_like(qr/test_mail_address.*requires a valid email/);
    $app->post_ok({ %test, email_address_main => 'テスト@example.test' });
    $app->content_like(qr/email_address_main.*requires a valid email/);
    is_deeply \@sent, [];

    $app->post_ok({ %test, test_mail_address => " $test{test_mail_address} " });
    is_deeply \@sent, [[$test{email_address_main}, $test{test_mail_address}]];

    my $config = $app->_app->serialize_config(email_address_main => 'one@example.test,two@example.test');
    $app->post_ok({ __mode => 'retry', step => 'seed', config => $config });
    $app->content_like(qr/email_address_main.*requires a valid email/);
};

subtest 'SMTPAuth with a multibyte username' => sub {
    test_wizard(
        optional => {
            email_address_main => 'test@localhost.localdomain',
            mail_transfer      => 'smtp',
            smtp_auth          => 1,
            smtp_ssl           => 'ssl',
            smtp_server        => 'localhost',
            smtp_auth_username => 'テスト',
            smtp_auth_password => 'mt_smtp_pass',
        },
        mt_config => {
            like   => ['SMTPAuth ssl', 'SMTPUser テスト'],
            unlike => ['SMTPS ssl'],
        },
    );
};

subtest 'SMTPS' => sub {
    test_wizard(
        optional => {
            email_address_main => 'test@localhost.localdomain',
            mail_transfer      => 'smtp',
            smtp_ssl           => 'starttls',
            smtp_server        => 'localhost',
        },
        mt_config => {
            like   => ['SMTPS starttls'],
            unlike => ['SMTPAuth starttls'],
        },
    );
};

done_testing;
