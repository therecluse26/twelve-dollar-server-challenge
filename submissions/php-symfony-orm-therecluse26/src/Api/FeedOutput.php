<?php

declare(strict_types=1);

namespace App\Api;

use App\ReadModel\PostView;
use Symfony\Component\JsonStreamer\Attribute\JsonStreamable;

/**
 * GET /feed.
 */
#[JsonStreamable]
final readonly class FeedOutput
{
    /**
     * @param list<PostView> $posts
     */
    public function __construct(
        public array $posts,
    ) {
    }
}
