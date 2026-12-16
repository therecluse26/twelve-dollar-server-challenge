use laravel::db;
use laravel::http::StatusCode;
use laravel::prelude::*;
use serde::Serialize;

use super::post_id;
use crate::errors::ApiError;
use crate::http::guards::TokenUser;

/// The response of POST /posts/{id}/like, in SPEC.md's key order.
#[derive(Serialize)]
pub struct LikeOutput {
    liked: bool,
    already_liked: bool,
    post_id: i64,
}

/// The same statements as `php-symfony-gnugat`'s `PostLikeRepository` and `PostController::like()`: one
/// autocommitted `INSERT ... SELECT ... ON CONFLICT DO NOTHING`, and a second query only to tell 404 from 200.
pub async fn store(
    Authenticated(user): Authenticated<TokenUser>,
    Params(id): Params<String>,
) -> laravel::Result<(StatusCode, Json<LikeOutput>)> {
    let id = post_id(&id)?;
    let user_id = user.id;

    let added = db::query!(
        "INSERT INTO likes (user_id, post_id) SELECT {user_id}, id FROM posts WHERE id = {id} ON CONFLICT DO NOTHING"
    )
    .statement()
    .await?
    .rows_affected()
        == 1;

    if !added
        && db::query!("SELECT 1 FROM posts WHERE id = {id}")
            .scalar::<i64>()
            .await?
            .is_none()
    {
        return Err(ApiError::PostNotFound.into());
    }

    Ok((
        if added { StatusCode::CREATED } else { StatusCode::OK },
        Json(LikeOutput {
            liked: true,
            already_liked: !added,
            post_id: id,
        }),
    ))
}
