//! A3: Axum with Diesel, a typed ORM that runs without async. The same queries as R1's models
//! (rust-laravel-gnugat): the feed loads 20 posts with a like-count subquery, then their authors with `IN`. One
//! post is 3 queries: the post, its author, its like count. A like finds the post, then inserts or ignores.
//!
//! The connection handling is A1's: each runtime thread has its own connection and calls SQLite directly, so A1
//! and A3 differ only in the ORM. Diesel reuses the compiled statements of queries with a fixed shape.

mod api;

use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::{Arc, OnceLock};

use axum::Router;
use axum::body::Bytes;
use axum::extract::{Path, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::Response;
use axum::routing::{get, post};
use diesel::connection::SimpleConnection;
use diesel::dsl::sql;
use diesel::prelude::*;
use diesel::sql_types::BigInt;

use api::{ApiError, Jwt, LikeOutput, PostOutput, PostView};

diesel::table! {
    users (id) {
        id -> BigInt,
        username -> Text,
        created_at -> Text,
    }
}

diesel::table! {
    posts (id) {
        id -> BigInt,
        user_id -> BigInt,
        body -> Text,
        created_at -> Text,
    }
}

diesel::table! {
    likes (user_id, post_id) {
        user_id -> BigInt,
        post_id -> BigInt,
        created_at -> Text,
    }
}

diesel::joinable!(posts -> users (user_id));
diesel::allow_tables_to_appear_in_same_query!(users, posts, likes);

#[derive(Queryable, Selectable)]
#[diesel(table_name = posts)]
struct Post {
    id: i64,
    user_id: i64,
    body: String,
    created_at: String,
}

#[derive(Queryable, Selectable)]
#[diesel(table_name = users)]
struct User {
    id: i64,
    username: String,
}

#[derive(Insertable)]
#[diesel(table_name = posts)]
struct NewPost<'a> {
    user_id: i64,
    body: &'a str,
}

#[derive(Insertable)]
#[diesel(table_name = likes)]
struct NewLike {
    user_id: i64,
    post_id: i64,
}

static SQLITE_PATH: OnceLock<String> = OnceLock::new();

thread_local! {
    static DB: RefCell<Option<SqliteConnection>> = const { RefCell::new(None) };
}

/// R2's connection settings: WAL, synchronous=NORMAL, a 5 s busy timeout
fn open() -> Result<SqliteConnection, ApiError> {
    let mut conn = SqliteConnection::establish(SQLITE_PATH.get().expect("SQLITE_PATH")).map_err(|_| ApiError::Internal)?;
    conn.batch_execute("PRAGMA busy_timeout = 5000; PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;")
        .map_err(|_| ApiError::Internal)?;
    Ok(conn)
}

/// Runs `f` with this thread's connection, opened on first use
fn db<T>(f: impl FnOnce(&mut SqliteConnection) -> QueryResult<T>) -> Result<T, ApiError> {
    DB.with(|cell| {
        let mut slot = cell.borrow_mut();
        if slot.is_none() {
            *slot = Some(open()?);
        }
        f(slot.as_mut().unwrap()).map_err(|_| ApiError::Internal)
    })
}

/// R1's `with_count(Post::likes)`: a correlated subquery column
fn like_count() -> diesel::expression::SqlLiteral<BigInt> {
    sql::<BigInt>("(SELECT COUNT(*) FROM likes WHERE likes.post_id = posts.id)")
}

async fn health() -> Response {
    api::health(db(|c| c.batch_execute("SELECT 1")).map_err(|_| "SELECT 1 failed".to_owned()))
}

async fn feed() -> Result<Response, ApiError> {
    let posts = db(|c| {
        let posts: Vec<(Post, i64)> = posts::table
            .select((Post::as_select(), like_count()))
            .order((posts::created_at.desc(), posts::id.desc()))
            .limit(20)
            .load(c)?;
        let ids: Vec<i64> = posts.iter().map(|(post, _)| post.user_id).collect();
        let authors: HashMap<i64, String> = users::table
            .filter(users::id.eq_any(ids))
            .select(User::as_select())
            .load(c)?
            .into_iter()
            .map(|user| (user.id, user.username))
            .collect();
        Ok((posts, authors))
    })
    .map(|(posts, authors)| {
        posts
            .into_iter()
            .map(|(post, like_count)| PostView {
                id: post.id,
                author: authors.get(&post.user_id).cloned().unwrap_or_default(),
                body: post.body,
                created_at: post.created_at,
                like_count,
            })
            .collect::<Vec<_>>()
    })?;

    #[derive(serde::Serialize)]
    struct Feed {
        posts: Vec<PostView>,
    }
    Ok(api::json(StatusCode::OK, &Feed { posts }))
}

async fn show(Path(id): Path<String>) -> Result<Response, ApiError> {
    let id = api::post_id(&id)?;
    let found = db(|c| {
        let Some(post) = posts::table.find(id).select(Post::as_select()).first(c).optional()? else {
            return Ok(None);
        };
        let author: User = users::table.find(post.user_id).select(User::as_select()).first(c)?;
        let like_count: i64 = likes::table.filter(likes::post_id.eq(post.id)).count().get_result(c)?;
        Ok(Some((post, author, like_count)))
    })?;
    let (post, author, like_count) = found.ok_or(ApiError::PostNotFound)?;
    let post = PostView { id: post.id, body: post.body, created_at: post.created_at, author: author.username, like_count };
    Ok(api::json(StatusCode::OK, &PostOutput { post }))
}

async fn store(State(jwt): State<Arc<Jwt>>, headers: HeaderMap, body: Bytes) -> Result<Response, ApiError> {
    let user = jwt.user(&headers)?;
    let body = api::new_post_body(&body)?;
    let post: Post = db(|c| {
        diesel::insert_into(posts::table)
            .values(&NewPost { user_id: user.id, body: &body })
            .returning(Post::as_returning())
            .get_result(c)
    })?;
    let post = PostView { id: post.id, body: post.body, created_at: post.created_at, author: user.username, like_count: 0 };
    Ok(api::json(StatusCode::CREATED, &PostOutput { post }))
}

async fn like(State(jwt): State<Arc<Jwt>>, headers: HeaderMap, Path(id): Path<String>) -> Result<Response, ApiError> {
    let user = jwt.user(&headers)?;
    let id = api::post_id(&id)?;
    let added = db(|c| {
        let Some(post) = posts::table.find(id).select(Post::as_select()).first(c).optional()? else {
            return Ok(None);
        };
        let inserted = diesel::insert_or_ignore_into(likes::table)
            .values(&NewLike { user_id: user.id, post_id: post.id })
            .execute(c)?;
        Ok(Some(inserted == 1))
    })?
    .ok_or(ApiError::PostNotFound)?;
    let status = if added { StatusCode::CREATED } else { StatusCode::OK };
    Ok(api::json(status, &LikeOutput { liked: true, already_liked: !added, post_id: id }))
}

#[tokio::main]
async fn main() {
    SQLITE_PATH.set(std::env::var("SQLITE_PATH").expect("SQLITE_PATH")).unwrap();
    std::sync::LazyLock::force(&api::STARTED);

    let app = Router::new()
        .route("/health", get(health))
        .route("/feed", get(feed))
        .route("/posts", post(store))
        .route("/posts/{id}", get(show))
        .route("/posts/{id}/like", post(like))
        .fallback(api::not_found)
        .with_state(Arc::new(Jwt::from_env()));

    let listener = tokio::net::TcpListener::bind(api::address()).await.expect("bind");
    axum::serve(listener, app.into_make_service()).await.expect("serve");
}
