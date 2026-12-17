//! Counts how often SQLite re-prepares a statement (SQLITE_STMTSTATUS_REPREPARE) over 1,000 runs, with one statement
//! run again and again, and with rusqlite's statement cache (`prepare_cached`), as R2 and A1 run their reads.
//!
//!     cargo run --release -- /path/to/a/copy/of/seed/feed.db
use rusqlite::{Connection, StatementStatus};

fn main() {
    let c = Connection::open(std::env::args().nth(1).expect("usage: reprepare <feed.db copy>")).unwrap();
    let post = "json_object('id', p.id, 'body', p.body, 'created_at', p.created_at, 'author', u.username, \
                'like_count', (SELECT COUNT(l.post_id) FROM likes l WHERE l.post_id = p.id))";
    let cases = [
        ("GET /posts/:id (R2, A1)", format!("SELECT json_object('post', json(post)) FROM (SELECT p.id, p.created_at, {post} AS post FROM posts p JOIN users u ON u.id = p.user_id WHERE p.id = ?1)"), true),
        ("GET /feed (R2, A1), LIMIT ?1", format!("SELECT json_object('posts', json_group_array(json(post) ORDER BY created_at DESC, id DESC)) FROM (SELECT p.id, p.created_at, {post} AS post FROM posts p JOIN users u ON u.id = p.user_id ORDER BY p.created_at DESC, p.id DESC LIMIT ?1)"), false),
        ("GET /feed, LIMIT 20 in the SQL", format!("SELECT json_object('posts', json_group_array(json(post) ORDER BY created_at DESC, id DESC)) FROM (SELECT p.id, p.created_at, {post} AS post FROM posts p JOIN users u ON u.id = p.user_id ORDER BY p.created_at DESC, p.id DESC LIMIT 20) WHERE ?1 = ?1"), false),
        ("posts by id, no join", "SELECT p.body FROM posts p WHERE p.id = ?1".to_owned(), true),
        ("posts by id, with join", "SELECT p.body, u.username FROM posts p JOIN users u ON u.id = p.user_id WHERE p.id = ?1".to_owned(), true),
    ];
    for (name, sql, by_id) in &cases {
        let value = |i: i64| if *by_id { 1 + i * 37 } else { 20 };
        let mut once = c.prepare(sql).unwrap();
        for i in 0..1000 {
            let mut rows = once.query([value(i)]).unwrap();
            while rows.next().unwrap().is_some() {}
        }
        for i in 0..1000 {
            let mut cached = c.prepare_cached(sql).unwrap();
            let mut rows = cached.query([value(i)]).unwrap();
            while rows.next().unwrap().is_some() {}
        }
        let cached = c.prepare_cached(sql).unwrap().get_status(StatementStatus::RePrepare);
        println!("{name:32} one statement: {:4}   prepare_cached: {cached:4}  (re-prepares per 1,000 runs)",
                 once.get_status(StatementStatus::RePrepare));
    }
}
