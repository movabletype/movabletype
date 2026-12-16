use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib"; # t/lib
use Test::More;
use MT::Test::Env;
our $test_env;
BEGIN {
    $test_env = MT::Test::Env->new;
    $ENV{MT_CONFIG} = $test_env->config_file;
}

use MT::Test::Tag;
plan tests => (1 + 2) * blocks;

use MT;
use MT::Test;
use MT::Test::Permission;

filters {
    template => [qw( chomp )],
    expected => [qw( chomp )],
};

my $blog_id         = 1;
my $category_set_id = 1;

$test_env->prepare_fixture(sub {
    MT::Test->init_db;

    my $foo = MT::Test::Permission->make_folder(
        blog_id => $blog_id,
        label => 'foo',
    );
    my $bar = MT::Test::Permission->make_folder(
        blog_id => $blog_id,
        label => 'bar',
    );
    my $baz = MT::Test::Permission->make_folder(
        blog_id => $blog_id,
        label => 'baz',
    );

    my $category_set
        = MT::Test::Permission->make_category_set( blog_id => $blog_id );
    $category_set->id($category_set_id);
    $category_set->save or die $category_set->errstr;
    if ( $category_set->id != $category_set_id ) {
        die 'category_set->id is ' . ( $category_set->id || 'not set' );
    }
});

MT::Test::Tag->run_perl_tests($blog_id);
MT::Test::Tag->run_php_tests($blog_id);

__END__

=== MTSubFolders glue
--- template
<mt:SubFolders top="1" glue=","><mt:FolderLabel></mt:SubFolders>
--- expected
bar,baz,foo

=== MTTopLevelFolders glue
--- template
<mt:TopLevelFolders glue="|"><mt:FolderLabel></mt:TopLevelFolders>
--- expected
bar|baz|foo

=== MTSubFolders zero glue
--- template
<mt:SubFolders top="1" glue="0"><mt:FolderLabel></mt:SubFolders>
--- expected
bar0baz0foo

=== MTSubFolders glue skips empty middle output
--- template
<mt:SubFolders top="1" glue="|"><mt:If tag="FolderLabel" ne="baz"><mt:FolderLabel></mt:If></mt:SubFolders>
--- expected
bar|foo

=== MTSubFolders nested glue restores outer state
--- template
<mt:SubFolders top="1" glue="|"><mt:FolderLabel>[<mt:SubFolders top="1" glue=","><mt:FolderLabel></mt:SubFolders>]</mt:SubFolders>
--- expected
bar[bar,baz,foo]|baz[bar,baz,foo]|foo[bar,baz,foo]

=== MTSubFolders top="1"
--- template
<MTSubFolders top="1"><MTFolderLabel>
</MTSubFolders>
--- expected
bar
baz
foo

=== MTSubFolders top="1" category_set_id="1"
--- template
<MTSubFolders top="1" category_set_id="1"><MTFolderLabel>
</MTSubFolders>
--- expected
bar
baz
foo

=== MTSubFolders with category_set context
--- template
<MTCategorySets id="1"><MTSubFolders top="1"><MTFolderLabel>
</MTSubFolders></MTCategorySets>
--- expected
bar
baz
foo
