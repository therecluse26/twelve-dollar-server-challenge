use laravel::db;
use laravel::http::{Response, StatusCode};
use laravel::prelude::*;
use serde::Serialize;

use super::post_id;
use crate::errors::ApiError;
use crate::http::guards::TokenUser;

// The same data access as `php-symfony-gnugat`'s `PostRepository`, query for query: one SQL statement per read,
// with SQLite writing the whole response body (`json_object()`, `json_group_array()`), and one statement per write.
// The framework's router, guards and validation are unchanged from `rust-laravel-gnugat`. Only the ORM is gone.

const FEED_SIZE: i64 = 20;

#[laravel::input]
#[validate(authenticated)]
pub struct NewPost {
    #[validate(
        required.message("body is required"),
        max_length(500).message("body must be at most 500 characters"),
        invalid = "body is required",
    )]
    pub body: String,
}

/// A body SQLite already wrote as JSON, sent as is.
fn json_body(json: String) -> Response {
    json.with_header("content-type", "application/json")
}

pub async fn index() -> laravel::Result<Response> {
    let limit = FEED_SIZE;
    let json = db::query!(
        "SELECT json_object('posts', json_group_array(json(post) ORDER BY created_at DESC, id DESC)) \
           FROM (SELECT p.id, p.created_at, \
                        json_object( \
                            'id', p.id, \
                            'body', p.body, \
                            'created_at', p.created_at, \
                            'author', u.username, \
                            'like_count', (SELECT COUNT(l.post_id) FROM likes l WHERE l.post_id = p.id) \
                        ) AS post \
                   FROM posts p \
                   JOIN users u ON u.id = p.user_id \
                  ORDER BY p.created_at DESC, p.id DESC LIMIT {limit})"
    )
    .scalar::<String>()
    .await?
    .ok_or(ApiError::Internal)?;

    Ok(json_body(json))
}

pub async fn show(Params(id): Params<String>) -> laravel::Result<Response> {
    let id = post_id(&id)?;
    let json = db::query!(
        "SELECT json_object('post', json(post)) \
           FROM (SELECT p.id, p.created_at, \
                        json_object( \
                            'id', p.id, \
                            'body', p.body, \
                            'created_at', p.created_at, \
                            'author', u.username, \
                            'like_count', (SELECT COUNT(l.post_id) FROM likes l WHERE l.post_id = p.id) \
                        ) AS post \
                   FROM posts p \
                   JOIN users u ON u.id = p.user_id \
                  WHERE p.id = {id})"
    )
    .scalar::<String>()
    .await?
    .ok_or(ApiError::PostNotFound)?;

    Ok(json_body(json))
}

pub async fn store(
    Authenticated(user): Authenticated<TokenUser>,
    Valid(input): Valid<NewPost>,
) -> laravel::Result<(StatusCode, Json<PostOutput>)> {
    let user_id = user.id;
    let body = input.body;
    let row = db::query!("INSERT INTO posts (user_id, body) VALUES ({user_id}, {body}) RETURNING id, created_at")
        .insert_returning()
        .await?
        .ok_or(ApiError::Internal)?;
    let id: i64 = row.try_get("id")?;
    let created_at: String = row.try_get("created_at")?;

    // The author is the token's username, as given (it isn't looked up), and a new post has no likes
    Ok((
        StatusCode::CREATED,
        Json(PostOutput {
            post: PostView {
                id,
                body,
                created_at,
                author: user.username,
                like_count: 0,
            },
        }),
    ))
}

/// The post object of the API, in SPEC.md's key order (the same order as the reads' `json_object()`).
#[derive(Serialize)]
pub struct PostView {
    id: i64,
    body: String,
    created_at: String,
    author: String,
    like_count: i64,
}

#[derive(Serialize)]
pub struct PostOutput {
    post: PostView,
}
