//! What the 3 Axum entries share, apart from data access: the errors, the JWT check, the id and body rules (SPEC.md).
//! Each check is the same as in R2 (rust-laravel-rawsql-therecluse26).

use std::sync::LazyLock;
use std::time::Instant;

use axum::http::{HeaderMap, StatusCode, header};
use axum::response::{IntoResponse, Response};
use jsonwebtoken::{Algorithm, DecodingKey, Validation};
use serde::Serialize;
use serde_json::Value;

pub static STARTED: LazyLock<Instant> = LazyLock::new(Instant::now);

/// The API's errors, with the status and message SPEC.md gives each
#[derive(Debug)]
pub enum ApiError {
    MissingBearerToken,
    InvalidToken,
    InvalidTokenPayload,
    InvalidPostId,
    PostNotFound,
    MalformedJson,
    BodyRequired,
    BodyTooLong,
    NotFound,
    Internal,
}

impl ApiError {
    fn parts(&self) -> (StatusCode, &'static str) {
        match self {
            Self::MissingBearerToken => (StatusCode::UNAUTHORIZED, "missing bearer token"),
            Self::InvalidToken => (StatusCode::UNAUTHORIZED, "invalid or expired token"),
            Self::InvalidTokenPayload => (StatusCode::UNAUTHORIZED, "invalid token payload"),
            Self::InvalidPostId => (StatusCode::BAD_REQUEST, "invalid post id"),
            Self::PostNotFound => (StatusCode::NOT_FOUND, "post not found"),
            Self::MalformedJson => (StatusCode::BAD_REQUEST, "malformed JSON body"),
            Self::BodyRequired => (StatusCode::BAD_REQUEST, "body is required"),
            Self::BodyTooLong => (StatusCode::BAD_REQUEST, "body must be at most 500 characters"),
            Self::NotFound => (StatusCode::NOT_FOUND, "not found"),
            Self::Internal => (StatusCode::INTERNAL_SERVER_ERROR, "internal server error"),
        }
    }
}

#[derive(Serialize)]
struct ErrorBody {
    error: &'static str,
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        let (status, error) = self.parts();
        json(status, &ErrorBody { error })
    }
}

/// A serde value as a compact JSON response
pub fn json<T: Serialize>(status: StatusCode, value: &T) -> Response {
    match serde_json::to_vec(value) {
        Ok(body) => raw_json(status, body),
        Err(_) => ApiError::Internal.into_response(),
    }
}

/// A body that is already JSON, sent as is
pub fn raw_json(status: StatusCode, body: impl Into<axum::body::Body>) -> Response {
    (status, [(header::CONTENT_TYPE, "application/json")], body.into()).into_response()
}

pub async fn not_found() -> ApiError {
    ApiError::NotFound
}

/// The user a token names: not looked up (SPEC.md)
pub struct TokenUser {
    pub id: i64,
    pub username: String,
}

/// HS256 bearer tokens signed with JWT_SECRET, with no leeway on `exp`, as R2's guard
pub struct Jwt {
    key: DecodingKey,
    validation: Validation,
}

impl Jwt {
    pub fn from_env() -> Self {
        let secret = std::env::var("JWT_SECRET").expect("JWT_SECRET");
        let mut validation = Validation::new(Algorithm::HS256);
        validation.leeway = 0;
        Self { key: DecodingKey::from_secret(secret.as_bytes()), validation }
    }

    pub fn user(&self, headers: &HeaderMap) -> Result<TokenUser, ApiError> {
        let token = headers
            .get(header::AUTHORIZATION)
            .and_then(|value| value.to_str().ok())
            .and_then(|value| value.strip_prefix("Bearer "))
            .ok_or(ApiError::MissingBearerToken)?;

        let claims = jsonwebtoken::decode::<Value>(token, &self.key, &self.validation)
            .map_err(|_| ApiError::InvalidToken)?
            .claims;

        let id = claims["sub"]
            .as_str()
            .filter(|sub| !sub.starts_with('0') && sub.bytes().all(|byte| byte.is_ascii_digit()))
            .and_then(|sub| sub.parse::<i64>().ok())
            .ok_or(ApiError::InvalidTokenPayload)?;
        let username = claims["username"].as_str().ok_or(ApiError::InvalidTokenPayload)?;

        Ok(TokenUser { id, username: username.to_owned() })
    }
}

/// A post id from the URL: a positive integer, else 400
pub fn post_id(param: &str) -> Result<i64, ApiError> {
    if param.is_empty() || param.starts_with('0') || !param.bytes().all(|byte| byte.is_ascii_digit()) {
        return Err(ApiError::InvalidPostId);
    }
    param.parse().map_err(|_| ApiError::PostNotFound)
}

/// The body of POST /posts: valid JSON, with `body` a string of 1 to 500 characters after trimming
pub fn new_post_body(bytes: &[u8]) -> Result<String, ApiError> {
    let value: Value = serde_json::from_slice(bytes).map_err(|_| ApiError::MalformedJson)?;
    let body = value.get("body").and_then(Value::as_str).map(str::trim).unwrap_or("");
    if body.is_empty() {
        return Err(ApiError::BodyRequired);
    }
    if body.chars().count() > 500 {
        return Err(ApiError::BodyTooLong);
    }
    Ok(body.to_owned())
}

/// The post object of the API, in SPEC.md's key order
#[derive(Serialize)]
pub struct PostView {
    pub id: i64,
    pub body: String,
    pub created_at: String,
    pub author: String,
    pub like_count: i64,
}

#[derive(Serialize)]
pub struct PostOutput {
    pub post: PostView,
}

#[derive(Serialize)]
pub struct LikeOutput {
    pub liked: bool,
    pub already_liked: bool,
    pub post_id: i64,
}

#[derive(Serialize)]
pub struct Health {
    pub status: &'static str,
    pub db: &'static str,
    pub uptime_s: u64,
}

#[derive(Serialize)]
pub struct Degraded {
    pub status: &'static str,
    pub db: &'static str,
    pub error: String,
}

pub fn health(result: Result<(), String>) -> Response {
    match result {
        Ok(()) => json(StatusCode::OK, &Health { status: "ok", db: "ok", uptime_s: STARTED.elapsed().as_secs() }),
        Err(error) => json(StatusCode::SERVICE_UNAVAILABLE, &Degraded { status: "degraded", db: "unreachable", error }),
    }
}

/// HOST:PORT from the environment (SPEC.md)
pub fn address() -> String {
    format!("{}:{}", std::env::var("HOST").expect("HOST"), std::env::var("PORT").expect("PORT"))
}
