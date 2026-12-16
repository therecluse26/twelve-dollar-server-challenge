<?php

namespace App\Repositories;

use App\Http\CreatePostPayload;
use App\Models\User;
use Illuminate\Support\Facades\DB;

/**
 * Plain SQL through Laravel's database layer: php-symfony-gnugat's PostRepository, statement for statement. SQLite
 * writes the response JSON of the reads, and the write is one INSERT.
 */
final class PostRepository
{
    /**
     * One row per post: the post object of the API, with its author and its like count as of now. Copied from
     * php-symfony-gnugat's src/Repository/PostRepository.php.
     */
    private const string POST_SQL = <<<'SQL'
    SELECT p.id, p.created_at,
           json_object(
               'id', p.id,
               'body', p.body,
               'created_at', p.created_at,
               'author', u.username,
               'like_count', (SELECT COUNT(l.post_id) FROM likes l WHERE l.post_id = p.id)
           ) AS post
      FROM posts p
      JOIN users u ON u.id = p.user_id
    SQL;

    /**
     * The response of GET /feed: {"posts":[...]}.
     */
    public function findFeedJson(int $limit): string
    {
        $json = DB::scalar(
            "SELECT json_object('posts', json_group_array(json(post) ORDER BY created_at DESC, id DESC))"
            .' FROM ('.self::POST_SQL.' ORDER BY p.created_at DESC, p.id DESC LIMIT ?)',
            [$limit],
        );
        if (! \is_string($json)) {
            throw new \LogicException('an aggregate query returns one row');
        }

        return $json;
    }

    /**
     * The response of GET /posts/{id}: {"post":{...}}, or null when there is no such post.
     */
    public function findPostJson(int $id): ?string
    {
        $json = DB::scalar(
            "SELECT json_object('post', json(post)) FROM (".self::POST_SQL.' WHERE p.id = ?)',
            [$id],
        );

        return \is_string($json) ? $json : null;
    }

    public function exists(int $id): bool
    {
        return DB::scalar('SELECT 1 FROM posts WHERE id = ?', [$id]) !== null;
    }

    /**
     * Inserts the post of POST /posts: one autocommitted statement, committed once its RETURNING row is read. The
     * author's username comes from the token, and a new post has no likes.
     *
     * @return array{id: int, body: string, created_at: string, author: string, like_count: int}
     */
    public function create(User $author, CreatePostPayload $payload): array
    {
        $row = DB::select(
            'INSERT INTO posts (user_id, body) VALUES (?, ?) RETURNING id, created_at',
            [$author->id, $payload->body],
        )[0] ?? throw new \LogicException('INSERT ... RETURNING returns the new row');

        return [
            'id' => $row->id,
            'body' => $payload->body,
            'created_at' => $row->created_at,
            'author' => $author->username,
            'like_count' => 0,
        ];
    }
}
