<?php

namespace App\Http;

use Illuminate\Http\Request;

/**
 * Request body of POST /posts: `{"body":"..."}`, its body trimmed. php-symfony-gnugat's CreatePostPayload, check for
 * check and message for message (a small hand-written check, no validator).
 */
final readonly class CreatePostPayload
{
    private function __construct(
        public string $body,
    ) {
    }

    /**
     * Aborts with a 400 when the body isn't JSON, or `body` is missing, not a string, blank, or longer than 500
     * characters once trimmed.
     */
    public static function fromRequest(Request $request): self
    {
        try {
            $payload = json_decode($request->getContent(), true, flags: \JSON_THROW_ON_ERROR);
        } catch (\JsonException) {
            abort(400, 'malformed JSON body');
        }

        $body = \is_array($payload) ? $payload['body'] ?? null : null;
        if (! \is_string($body) || '' === $body = trim($body)) {
            abort(400, 'body is required');
        }

        if (mb_strlen($body) > 500) {
            abort(400, 'body must be at most 500 characters');
        }

        return new self($body);
    }
}
