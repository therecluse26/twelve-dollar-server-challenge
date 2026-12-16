<?php

declare(strict_types=1);

namespace App\Repository;

use Doctrine\DBAL\Connection;

final readonly class PostLikeRepository
{
    public function __construct(
        private Connection $connection,
    ) {
    }

    /**
     * The user likes the post: true when the like was added, false when they had already liked it.
     *
     * The post is found through the ORM first (PostController::like()). As in rust-laravel-gnugat
     * (`db::table("likes").insert_or_ignore()`) and php-laravel-gnugat (`Like::insertOrIgnore()`), the insert goes
     * through the query layer: one autocommitted statement, the primary key turns a repeat into 0 rows inserted.
     */
    public function add(int $userId, int $postId): bool
    {
        return 1 === $this->connection->executeStatement(
            'INSERT INTO likes (user_id, post_id) VALUES (?, ?) ON CONFLICT DO NOTHING',
            [
                $userId,
                $postId,
            ],
        );
    }
}
