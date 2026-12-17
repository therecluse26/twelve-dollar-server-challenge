//! A2: Axum with SeaORM, an async ORM on sqlx. The same queries as R1's models (rust-laravel-gnugat): the feed
//! loads 20 posts with a like-count subquery, then their authors with `IN`. One post is 3 queries: the post, its
//! author, its like count. A like finds the post, then inserts or ignores.
//!
//! SeaORM's defaults: its sqlx pool, where each SQLite connection runs on its own worker thread and gets each
//! query over a channel, and sqlx's cache of compiled statements. Only its statement log is off.

mod api;

use std::collections::HashMap;
use std::sync::Arc;
use std::time::Duration;

use axum::Router;
use axum::body::Bytes;
use axum::extract::{Path, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::Response;
use axum::routing::{get, post};
use sea_orm::sea_query::{Expr, OnConflict};
use sea_orm::sqlx::sqlite::{SqliteJournalMode, SqliteSynchronous};
use sea_orm::{
    ActiveModelTrait, ColumnTrait, ConnectOptions, Database, DatabaseConnection, EntityTrait, FromQueryResult,
    PaginatorTrait, QueryFilter, QueryOrder, QuerySelect, Set,
};

use api::{ApiError, Jwt, LikeOutput, PostOutput, PostView};

mod user {
    use sea_orm::entity::prelude::*;

    #[derive(Clone, Debug, PartialEq, DeriveEntityModel)]
    #[sea_orm(table_name = "users")]
    pub struct Model {
        #[sea_orm(primary_key)]
        pub id: i64,
        pub username: String,
        pub created_at: String,
    }

    #[derive(Copy, Clone, Debug, EnumIter, DeriveRelation)]
    pub enum Relation {}

    impl ActiveModelBehavior for ActiveModel {}
}

mod post {
    use sea_orm::entity::prelude::*;

    #[derive(Clone, Debug, PartialEq, DeriveEntityModel)]
    #[sea_orm(table_name = "posts")]
    pub struct Model {
        #[sea_orm(primary_key)]
        pub id: i64,
        pub user_id: i64,
        pub body: String,
        pub created_at: String,
    }

    #[derive(Copy, Clone, Debug, EnumIter, DeriveRelation)]
    pub enum Relation {}

    impl ActiveModelBehavior for ActiveModel {}
}

mod like {
    use sea_orm::entity::prelude::*;

    #[derive(Clone, Debug, PartialEq, DeriveEntityModel)]
    #[sea_orm(table_name = "likes")]
    pub struct Model {
        #[sea_orm(primary_key, auto_increment = false)]
        pub user_id: i64,
        #[sea_orm(primary_key, auto_increment = false)]
        pub post_id: i64,
        pub created_at: String,
    }

    #[derive(Copy, Clone, Debug, EnumIter, DeriveRelation)]
    pub enum Relation {}

    impl ActiveModelBehavior for ActiveModel {}
}

/// A post with R1's `with_count(Post::likes)`
#[derive(FromQueryResult)]
struct PostWithCount {
    id: i64,
    user_id: i64,
    body: String,
    created_at: String,
    like_count: i64,
}

struct App {
    db: DatabaseConnection,
    jwt: Jwt,
}

type AppState = State<Arc<App>>;

fn internal<E>(_: E) -> ApiError {
    ApiError::Internal
}

async fn health(State(app): AppState) -> Response {
    api::health(app.db.ping().await.map_err(|error| error.to_string()))
}

async fn feed(State(app): AppState) -> Result<Response, ApiError> {
    let posts = post::Entity::find()
        .column_as(Expr::cust("(SELECT COUNT(*) FROM likes WHERE likes.post_id = posts.id)"), "like_count")
        .order_by_desc(post::Column::CreatedAt)
        .order_by_desc(post::Column::Id)
        .limit(20)
        .into_model::<PostWithCount>()
        .all(&app.db)
        .await
        .map_err(internal)?;
    let ids: Vec<i64> = posts.iter().map(|post| post.user_id).collect();
    let authors: HashMap<i64, String> = user::Entity::find()
        .filter(user::Column::Id.is_in(ids))
        .all(&app.db)
        .await
        .map_err(internal)?
        .into_iter()
        .map(|user| (user.id, user.username))
        .collect();
    let posts: Vec<PostView> = posts
        .into_iter()
        .map(|post| PostView {
            id: post.id,
            author: authors.get(&post.user_id).cloned().unwrap_or_default(),
            body: post.body,
            created_at: post.created_at,
            like_count: post.like_count,
        })
        .collect();

    #[derive(serde::Serialize)]
    struct Feed {
        posts: Vec<PostView>,
    }
    Ok(api::json(StatusCode::OK, &Feed { posts }))
}

async fn show(State(app): AppState, Path(id): Path<String>) -> Result<Response, ApiError> {
    let id = api::post_id(&id)?;
    let post = post::Entity::find_by_id(id).one(&app.db).await.map_err(internal)?.ok_or(ApiError::PostNotFound)?;
    let author = user::Entity::find_by_id(post.user_id).one(&app.db).await.map_err(internal)?.ok_or(ApiError::Internal)?;
    let like_count = like::Entity::find().filter(like::Column::PostId.eq(post.id)).count(&app.db).await.map_err(internal)?;
    let post = PostView {
        id: post.id,
        body: post.body,
        created_at: post.created_at,
        author: author.username,
        like_count: like_count as i64,
    };
    Ok(api::json(StatusCode::OK, &PostOutput { post }))
}

async fn store(State(app): AppState, headers: HeaderMap, body: Bytes) -> Result<Response, ApiError> {
    let user = app.jwt.user(&headers)?;
    let body = api::new_post_body(&body)?;
    let post = post::ActiveModel { user_id: Set(user.id), body: Set(body), ..Default::default() }
        .insert(&app.db)
        .await
        .map_err(internal)?;
    let post = PostView { id: post.id, body: post.body, created_at: post.created_at, author: user.username, like_count: 0 };
    Ok(api::json(StatusCode::CREATED, &PostOutput { post }))
}

async fn like(State(app): AppState, headers: HeaderMap, Path(id): Path<String>) -> Result<Response, ApiError> {
    let user = app.jwt.user(&headers)?;
    let id = api::post_id(&id)?;
    let post = post::Entity::find_by_id(id).one(&app.db).await.map_err(internal)?.ok_or(ApiError::PostNotFound)?;
    let inserted = like::Entity::insert(like::ActiveModel {
        user_id: Set(user.id),
        post_id: Set(post.id),
        ..Default::default()
    })
    .on_conflict(OnConflict::columns([like::Column::UserId, like::Column::PostId]).do_nothing().to_owned())
    .exec_without_returning(&app.db)
    .await
    .map_err(internal)?;
    let added = inserted == 1;
    let status = if added { StatusCode::CREATED } else { StatusCode::OK };
    Ok(api::json(status, &LikeOutput { liked: true, already_liked: !added, post_id: id }))
}

#[tokio::main]
async fn main() {
    std::sync::LazyLock::force(&api::STARTED);
    let path = std::env::var("SQLITE_PATH").expect("SQLITE_PATH");

    // R2's connection settings: WAL, synchronous=NORMAL, a 5 s busy timeout
    let mut options = ConnectOptions::new(format!("sqlite://{path}"));
    options.sqlx_logging(false).map_sqlx_sqlite_opts(|o| {
        o.journal_mode(SqliteJournalMode::Wal).synchronous(SqliteSynchronous::Normal).busy_timeout(Duration::from_secs(5))
    });
    let db = Database::connect(options).await.expect("connect");

    let app = Router::new()
        .route("/health", get(health))
        .route("/feed", get(feed))
        .route("/posts", post(store))
        .route("/posts/{id}", get(show))
        .route("/posts/{id}/like", post(like))
        .fallback(api::not_found)
        .with_state(Arc::new(App { db, jwt: Jwt::from_env() }));

    let listener = tokio::net::TcpListener::bind(api::address()).await.expect("bind");
    axum::serve(listener, app.into_make_service()).await.expect("serve");
}
