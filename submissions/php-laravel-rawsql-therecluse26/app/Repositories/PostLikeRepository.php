<?php

namespace App\Repositories;

use Illuminate\Support\Facades\DB;

final class PostLikeRepository
{
    /**
     * The user likes the post: true when the like was added, false when they had already liked it or there is no
     * such post. php-symfony-gnugat's statement: one autocommitted INSERT ... SELECT ... ON CONFLICT DO NOTHING.
     */
    public function add(int $userId, int $postId): bool
    {
        return DB::affectingStatement(
            'INSERT INTO likes (user_id, post_id) SELECT ?, id FROM posts WHERE id = ? ON CONFLICT DO NOTHING',
            [$userId, $postId],
        ) === 1;
    }
}
