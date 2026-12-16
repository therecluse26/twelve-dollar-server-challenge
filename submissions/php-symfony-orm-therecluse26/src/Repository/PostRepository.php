<?php

declare(strict_types=1);

namespace App\Repository;

use App\Controller\CreatePostPayload;
use App\Entity\Post;
use App\Entity\PostLike;
use App\Entity\User;
use App\ReadModel\PostView;
use App\Security\JwtUser;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\ORM\QueryBuilder;
use Doctrine\Persistence\ManagerRegistry;

/**
 * Doctrine ORM: the reads hydrate Post entities with their author (a fetch join) and their like count (a DQL
 * subselect), the Doctrine counterpart of Laravel's `Post::with('user')->withCount('likes')`. The write persists a
 * Post entity. This is the only part of php-symfony-gnugat that this entry changes (with the entities themselves,
 * restored from php-symfony-gnugat's history, and PostController's calls to this class).
 *
 * @extends ServiceEntityRepository<Post>
 */
class PostRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, Post::class);
    }

    /**
     * The newest posts, each with its author and its like count as of now.
     *
     * @return list<PostView>
     */
    public function findFeed(int $limit): array
    {
        /** @var list<array{0: Post, likeCount: int|string}> $rows */
        $rows = $this->withAuthorAndLikeCount()
            ->orderBy('p.createdAt', 'DESC')
            ->addOrderBy('p.id', 'DESC')
            ->setMaxResults($limit)
            ->getQuery()
            ->getResult();

        return array_map(self::view(...), $rows);
    }

    /**
     * One post with its author and its like count as of now, or null when there is no such post.
     */
    public function findView(int $id): ?PostView
    {
        /** @var array{0: Post, likeCount: int|string}|null $row */
        $row = $this->withAuthorAndLikeCount()
            ->where('p.id = :id')
            ->setParameter('id', $id)
            ->getQuery()
            ->getOneOrNullResult();

        return null === $row ? null : self::view($row);
    }

    /**
     * Persists the post of POST /posts. The author is a reference (it isn't loaded), its username comes from the
     * token, and a new post has no likes. flush() commits before the 201 is sent.
     */
    public function create(JwtUser $author, CreatePostPayload $payload): PostView
    {
        $entityManager = $this->getEntityManager();
        $post = Post::fromPayload(
            $entityManager->getReference(User::class, $author->id)
                ?? throw new \LogicException('a reference to a user'),
            $payload,
        );
        $entityManager->persist($post);
        $entityManager->flush();

        return new PostView(
            $post->getId() ?? throw new \LogicException('a flushed post has an id'),
            $post->getBody(),
            $post->getCreatedAt(),
            $author->username,
            0,
        );
    }

    private function withAuthorAndLikeCount(): QueryBuilder
    {
        return $this->createQueryBuilder('p')
            ->addSelect('u')
            ->join('p.author', 'u')
            ->addSelect(\sprintf(
                '(SELECT COUNT(IDENTITY(l.post)) FROM %s l WHERE l.post = p) AS likeCount',
                PostLike::class,
            ));
    }

    /**
     * @param array{0: Post, likeCount: int|string} $row
     */
    private static function view(array $row): PostView
    {
        $post = $row[0];

        return new PostView(
            $post->getId() ?? throw new \LogicException('a loaded post has an id'),
            $post->getBody(),
            $post->getCreatedAt(),
            $post->getAuthor()->getUsername(),
            (int) $row['likeCount'],
        );
    }
}
