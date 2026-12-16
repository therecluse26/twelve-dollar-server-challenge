<?php

namespace App\Database;

use Illuminate\Database\SQLiteConnection;
use PDO;
use PDOStatement;

/**
 * Reuses prepared statements per SQL string for the life of the PDO connection: in worker mode the connection
 * outlives requests, so each query is parsed and planned once instead of on every request. The same rules and limits
 * as php-symfony-gnugat's DBAL middleware (src/Doctrine/StatementReuse/StatementReuseConnection.php):
 *
 * - A statement is checked out of the pool (or prepared) for one query: two users of the same SQL at the same time
 *   never share one.
 * - It goes back to the pool only once its cursor is closed (closeCursor(), sqlite3_reset()), so pooled statements
 *   never hold a read snapshot open, or block a COMMIT.
 * - A statement whose execution failed is discarded.
 * - The pool belongs to one PDO object: when Laravel reconnects, nothing is reused.
 * - At most 128 SQL strings, 2 idle statements each.
 *
 * Statements cache the query plan, not data (challenge rule 5). Only select(), statement() and affectingStatement()
 * (everything this app runs) go through the pool. Laravel's own code is unchanged otherwise: the query events, the
 * fetch mode and the reconnect on a lost connection (run()) still apply.
 */
class StatementReuseSQLiteConnection extends SQLiteConnection
{
    private const MAX_SQL_STRINGS = 128;

    private const MAX_IDLE_PER_SQL = 2;

    /** @var array<string, list<PDOStatement>> */
    private array $idle = [];

    private ?PDO $poolPdo = null;

    public function select($query, $bindings = [], $useReadPdo = true, array $fetchUsing = [])
    {
        return $this->run($query, $bindings, function ($query, $bindings) use ($useReadPdo, $fetchUsing) {
            if ($this->pretending()) {
                return [];
            }

            $pdo = $this->getPdoForSelect($useReadPdo);
            $statement = $this->checkOut($pdo, 'select', $query);

            $this->bindValues($statement, $this->prepareBindings($bindings));

            $statement->execute();

            $rows = $statement->fetchAll(...$fetchUsing);

            $this->checkIn($pdo, 'select', $query, $statement);

            return $rows;
        });
    }

    public function statement($query, $bindings = [])
    {
        return $this->run($query, $bindings, function ($query, $bindings) {
            if ($this->pretending()) {
                return true;
            }

            $pdo = $this->getPdo();
            $statement = $this->checkOut($pdo, 'write', $query);

            $this->bindValues($statement, $this->prepareBindings($bindings));

            $this->recordsHaveBeenModified();

            $result = $statement->execute();

            $this->checkIn($pdo, 'write', $query, $statement);

            return $result;
        });
    }

    public function affectingStatement($query, $bindings = [])
    {
        return $this->run($query, $bindings, function ($query, $bindings) {
            if ($this->pretending()) {
                return 0;
            }

            $pdo = $this->getPdo();
            $statement = $this->checkOut($pdo, 'write', $query);

            $this->bindValues($statement, $this->prepareBindings($bindings));

            $statement->execute();

            $this->recordsHaveBeenModified(
                ($count = $statement->rowCount()) > 0
            );

            $this->checkIn($pdo, 'write', $query, $statement);

            return $count;
        });
    }

    /**
     * An idle statement for this SQL, or a new one. Statements for select() get Laravel's fetch mode when they're
     * prepared (and the StatementPrepared event), as Connection::select() does.
     */
    private function checkOut(PDO $pdo, string $kind, string $query): PDOStatement
    {
        if ($this->poolPdo !== $pdo) {
            $this->idle = [];
            $this->poolPdo = $pdo;
        }

        $key = $kind.':'.$query;
        if (($this->idle[$key] ?? []) !== []) {
            return array_pop($this->idle[$key]);
        }

        $statement = $pdo->prepare($query);

        return $kind === 'select' ? $this->prepared($statement) : $statement;
    }

    /**
     * Back to the pool, its cursor closed. Only called once the statement executed without an error.
     */
    private function checkIn(PDO $pdo, string $kind, string $query, PDOStatement $statement): void
    {
        $statement->closeCursor();
        if ($this->poolPdo !== $pdo) {
            return;
        }

        $key = $kind.':'.$query;
        $idle = $this->idle[$key] ?? null;
        if ($idle === null && count($this->idle) >= self::MAX_SQL_STRINGS) {
            return;
        }

        if (count($idle ?? []) < self::MAX_IDLE_PER_SQL) {
            $this->idle[$key][] = $statement;
        }
    }
}
