<?php

namespace App\Http\Controllers;

use App\Http\CreatePostPayload;
use App\Http\PostId;
use App\Repositories\PostRepository;
use Illuminate\Database\Eloquent\ModelNotFoundException;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Http\Response;

class PostController extends Controller
{
    private const FEED_SIZE = 20;

    public function __construct(
        private readonly PostRepository $posts,
    ) {
    }

    /**
     * SQLite writes the body (see PostRepository): it's sent as is.
     */
    public function index(): Response
    {
        return response($this->posts->findFeedJson(self::FEED_SIZE), 200, ['Content-Type' => 'application/json']);
    }

    public function show(string $id): Response
    {
        // bootstrap/app.php renders this exception as {"error":"post not found"}, as for php-laravel-gnugat's route
        // model binding
        $json = $this->posts->findPostJson(PostId::from($id)) ?? throw new ModelNotFoundException;

        return response($json, 200, ['Content-Type' => 'application/json']);
    }

    public function store(Request $request): JsonResponse
    {
        $post = $this->posts->create($request->user(), CreatePostPayload::fromRequest($request));

        return response()->json(['post' => $post], 201);
    }
}
