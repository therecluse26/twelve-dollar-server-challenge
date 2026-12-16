<?php

namespace App\Http\Controllers;

use App\Http\PostId;
use App\Repositories\PostLikeRepository;
use App\Repositories\PostRepository;
use Illuminate\Database\Eloquent\ModelNotFoundException;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class LikeController extends Controller
{
    public function __construct(
        private readonly PostRepository $posts,
        private readonly PostLikeRepository $likes,
    ) {
    }

    /**
     * php-symfony-gnugat's PostController::like(): the insert first, and a second query only to tell 404 from 200.
     */
    public function store(Request $request, string $id): JsonResponse
    {
        $id = PostId::from($id);
        $added = $this->likes->add($request->user()->id, $id);
        if (! $added && ! $this->posts->exists($id)) {
            // Rendered as {"error":"post not found"} (bootstrap/app.php)
            throw new ModelNotFoundException;
        }

        return response()->json([
            'liked' => true,
            'already_liked' => ! $added,
            'post_id' => $id,
        ], $added ? 201 : 200);
    }
}
