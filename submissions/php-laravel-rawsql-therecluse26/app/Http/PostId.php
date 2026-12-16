<?php

namespace App\Http;

/**
 * The {id} route parameter: a positive integer, or a 400 (a route constraint would make `/posts/abc` a 404). What
 * php-laravel-gnugat's Post::resolveRouteBinding() checks before Eloquent looks the post up.
 */
final class PostId
{
    public static function from(string $id): int
    {
        if (preg_match('/^[1-9][0-9]*$/D', $id) !== 1) {
            abort(400, 'invalid post id');
        }

        return (int) $id;
    }
}
