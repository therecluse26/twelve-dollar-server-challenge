<?php

// AUDIT ONLY, never in a scored run: bench/audit/audit.sh copies this file into an audit copy of a Symfony entry
// (src/AuditSqlLogMiddleware.php), rebuilds its cache, sends one request of each kind and keeps the log. It writes
// every statement the app sends to the driver (with its parameters, and BEGIN/COMMIT) to __AUDIT_LOG__.

declare(strict_types=1);

namespace App;

use Doctrine\Bundle\DoctrineBundle\Attribute\AsMiddleware;
use Doctrine\DBAL\Driver;
use Doctrine\DBAL\Driver\Connection;
use Doctrine\DBAL\Driver\Middleware;
use Doctrine\DBAL\Driver\Middleware\AbstractConnectionMiddleware;
use Doctrine\DBAL\Driver\Middleware\AbstractDriverMiddleware;
use Doctrine\DBAL\Driver\Middleware\AbstractStatementMiddleware;
use Doctrine\DBAL\Driver\Result;
use Doctrine\DBAL\Driver\Statement;
use Doctrine\DBAL\ParameterType;

#[AsMiddleware(priority: 1000)]
final class AuditSqlLogMiddleware implements Middleware
{
    public static function log(string $line): void
    {
        file_put_contents('__AUDIT_LOG__', $line."\n", \FILE_APPEND | \LOCK_EX);
    }

    public function wrap(Driver $driver): Driver
    {
        return new class($driver) extends AbstractDriverMiddleware {
            public function connect(#[\SensitiveParameter] array $params): Connection
            {
                AuditSqlLogMiddleware::log('-- connect');

                return new class(parent::connect($params)) extends AbstractConnectionMiddleware {
                    public function prepare(string $sql): Statement
                    {
                        return new class(parent::prepare($sql), $sql) extends AbstractStatementMiddleware {
                            private array $params = [];

                            public function __construct(Statement $statement, private readonly string $sql)
                            {
                                parent::__construct($statement);
                            }

                            public function bindValue(int|string $param, mixed $value, ParameterType $type): void
                            {
                                $this->params[$param] = $value;
                                parent::bindValue($param, $value, $type);
                            }

                            public function execute(): Result
                            {
                                AuditSqlLogMiddleware::log($this->sql.'  -- params '.json_encode(array_values($this->params)));

                                return parent::execute();
                            }
                        };
                    }

                    public function query(string $sql): Result
                    {
                        AuditSqlLogMiddleware::log($sql);

                        return parent::query($sql);
                    }

                    public function exec(string $sql): int|string
                    {
                        AuditSqlLogMiddleware::log($sql);

                        return parent::exec($sql);
                    }

                    public function beginTransaction(): void
                    {
                        AuditSqlLogMiddleware::log('BEGIN');
                        parent::beginTransaction();
                    }

                    public function commit(): void
                    {
                        AuditSqlLogMiddleware::log('COMMIT');
                        parent::commit();
                    }

                    public function rollBack(): void
                    {
                        AuditSqlLogMiddleware::log('ROLLBACK');
                        parent::rollBack();
                    }
                };
            }
        };
    }
}
