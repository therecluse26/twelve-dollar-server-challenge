<?php

/*
 * OPcache preload (php.d/laravel.prod.ini): loads the classes of the request path once, at server start, into shared
 * memory, as php-symfony-gnugat's config/preload.php does with the list Symfony's container writes at cache warmup.
 * Laravel writes no such list, so this loads every class of the packages that serve a request, from Composer's
 * authoritative class map (build.sh): the framework, Octane, Carbon, the Symfony components Laravel is built on, the
 * PSR interfaces, Monolog and the app itself. A class that can't be loaded (an optional dependency that isn't
 * installed) is skipped.
 */

$classMap = require __DIR__.'/vendor/composer/autoload_classmap.php';
require __DIR__.'/vendor/autoload.php';

$prefixes = [
    __DIR__.'/app/',
    __DIR__.'/vendor/laravel/framework/',
    __DIR__.'/vendor/laravel/octane/',
    __DIR__.'/vendor/nesbot/carbon/',
    __DIR__.'/vendor/symfony/',
    __DIR__.'/vendor/psr/',
    __DIR__.'/vendor/monolog/',
];
$prefixes = array_map(static fn (string $prefix): string => (realpath($prefix) ?: $prefix).'/', $prefixes);

// Classes that only exist for the console, testing or other servers than Swoole: never on the request path
// Also skipped: classes whose parent isn't installed (PHPStan, Mercure, OpenSwoole's table, Whoops), which PHP can't
// preload, and the other Octane servers' classes (Swoole's are preloaded: this entry runs on it)
$skip = '~/(Console|Testing|Tests?|RoadRunner|FrankenPhp|Commands|DependencyInjection|PHPStan|Mercure|Tables)/|Bundle\.php$'
    .'|/vendor/symfony/(console|var-dumper|process|finder|mailer|css-selector)/'
    .'|/vendor/symfony/http-kernel/(Bundle/|CacheWarmer/|Kernel\.php|KernelInterface\.php|HttpKernelBrowser\.php)'
    .'|/vendor/symfony/routing/(Loader/|Matcher/ExpressionLanguageProvider\.php)'
    .'|/vendor/symfony/http-foundation/Session/|/vendor/laravel/octane/src/WorkerExceptionInspector\.php~';

$loaded = 0;
$skipped = 0;
foreach ($classMap as $class => $file) {
    $file = realpath($file) ?: $file;
    $wanted = false;
    foreach ($prefixes as $prefix) {
        if (str_starts_with($file, $prefix)) {
            $wanted = true;
            break;
        }
    }
    if (!$wanted || preg_match($skip, $file)) {
        continue;
    }

    try {
        if (class_exists($class) || interface_exists($class) || trait_exists($class) || enum_exists($class)) {
            ++$loaded;
        }
    } catch (Throwable) {
        ++$skipped;
    }
}
