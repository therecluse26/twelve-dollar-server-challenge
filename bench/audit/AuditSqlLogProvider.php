<?php

// AUDIT ONLY, never in a scored run: bench/audit/audit.sh copies this file into an audit copy of a Laravel entry
// (app/Providers/AuditSqlLogProvider.php, added to bootstrap/providers.php), sends one request of each kind and keeps
// the log. It writes every statement Laravel's database layer runs (with its bindings, and BEGIN/COMMIT) to
// __AUDIT_LOG__. The connection's pragmas (SQLiteConnector) run before any listener: see config/database.php.

namespace App\Providers;

use Illuminate\Database\Events\TransactionBeginning;
use Illuminate\Database\Events\TransactionCommitted;
use Illuminate\Database\Events\TransactionRolledBack;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\ServiceProvider;

class AuditSqlLogProvider extends ServiceProvider
{
    public function boot(): void
    {
        $log = static fn (string $line) => file_put_contents('__AUDIT_LOG__', $line."\n", FILE_APPEND | LOCK_EX);
        DB::listen(fn ($query) => $log($query->sql.'  -- params '.json_encode($query->bindings)));
        Event::listen(TransactionBeginning::class, fn () => $log('BEGIN'));
        Event::listen(TransactionCommitted::class, fn () => $log('COMMIT'));
        Event::listen(TransactionRolledBack::class, fn () => $log('ROLLBACK'));
    }
}
