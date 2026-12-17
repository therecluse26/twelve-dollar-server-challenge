//! A1: Axum with rusqlite and R2's SQL, statement for statement. SQLite writes the reads' response JSON.
//!
//! Each runtime thread has its own connection and calls SQLite directly: a statement takes microseconds, so it
//! isn't sent to another thread. The server has 1 vCPU, so tokio runs 1 worker thread, with 1 connection.
//! Compiled statements are reused (`prepare_cached`).

mod api;

use std::cell::RefCell;
use std::sync::{Arc, OnceLock};

use axum::Router;
use axum::body::Bytes;
use axum::extract::{Path, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::Response;
use axum::routing::{get, post};
use rusqlite::{Connection, OptionalExtension};

use api::{ApiError, Jwt, LikeOutput, PostOutput, PostView};

static SQLITE_PATH: OnceLock<String> = OnceLock::new();

thread_local! {
    static DB: RefCell<Option<Connection>> = const { RefCell::new(None) };
}

/// R2's connection settings: WAL, synchronous=NORMAL, a 5 s busy timeout
fn open() -> rusqlite::Result<Connection> {
    let conn = Connection::open(SQLITE_PATH.get().expect("SQLITE_PATH"))?;
    conn.busy_timeout(std::time::Duration::from_secs(5))?;
    conn.execute_batch("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;")?;
    Ok(conn)
}

/// Runs `f` with this thread's connection, opened on first use
fn db<T>(f: impl FnOnce(&Connection) -> rusqlite::Result<T>) -> Result<T, ApiError> {
    DB.with(|cell| {
        let mut slot = cell.borrow_mut();
        if slot.is_none() {
            *slot = Some(open().map_err(|_| ApiError::Internal)?);
        }
        f(slot.as_ref().unwrap()).map_err(|_| ApiError::Internal)
    })
}

const FEED: &str = "SELECT json_object('posts', json_group_array(json(post) ORDER BY created_at DESC, id DESC)) \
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
          ORDER BY p.created_at DESC, p.id DESC LIMIT ?1)";

const SHOW: &str = "SELECT json_object('post', json(post)) \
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
          WHERE p.id = ?1)";

async fn health() -> Response {
    api::health(db(|c| c.prepare_cached("SELECT 1")?.query_row([], |_| Ok(()))).map_err(|_| "SELECT 1 failed".to_owned()))
}

async fn feed() -> Result<Response, ApiError> {
    let json: String = db(|c| c.prepare_cached(FEED)?.query_row([20], |row| row.get(0)))?;
    Ok(api::raw_json(StatusCode::OK, json))
}

async fn show(Path(id): Path<String>) -> Result<Response, ApiError> {
    let id = api::post_id(&id)?;
    let json: Option<String> = db(|c| c.prepare_cached(SHOW)?.query_row([id], |row| row.get(0)).optional())?;
    Ok(api::raw_json(StatusCode::OK, json.ok_or(ApiError::PostNotFound)?))
}

async fn store(State(jwt): State<Arc<Jwt>>, headers: HeaderMap, body: Bytes) -> Result<Response, ApiError> {
    let user = jwt.user(&headers)?;
    let body = api::new_post_body(&body)?;
    let (id, created_at): (i64, String) = db(|c| {
        c.prepare_cached("INSERT INTO posts (user_id, body) VALUES (?1, ?2) RETURNING id, created_at")?
            .query_row(rusqlite::params![user.id, body], |row| Ok((row.get(0)?, row.get(1)?)))
    })?;
    let post = PostView { id, body, created_at, author: user.username, like_count: 0 };
    Ok(api::json(StatusCode::CREATED, &PostOutput { post }))
}

async fn like(State(jwt): State<Arc<Jwt>>, headers: HeaderMap, Path(id): Path<String>) -> Result<Response, ApiError> {
    let user = jwt.user(&headers)?;
    let id = api::post_id(&id)?;
    let (added, exists) = db(|c| {
        let added = c
            .prepare_cached(
                "INSERT INTO likes (user_id, post_id) SELECT ?1, id FROM posts WHERE id = ?2 ON CONFLICT DO NOTHING",
            )?
            .execute([user.id, id])?
            == 1;
        let exists = added || c.prepare_cached("SELECT 1 FROM posts WHERE id = ?1")?.exists([id])?;
        Ok((added, exists))
    })?;
    if !exists {
        return Err(ApiError::PostNotFound);
    }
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
