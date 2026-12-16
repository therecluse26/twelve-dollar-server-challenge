<?php

// AUDIT ONLY (bench/audit/audit.sh): the PHP settings in effect for an entry, from FrankenPHP's own SAPI with the
// entry's ini folder and preload. JSON by default, phpinfo()'s HTML with ?html=1.

if (isset($_GET['html'])) {
    phpinfo();

    return;
}

$opcache = opcache_get_status(false) ?: [];
$preload = $opcache['preload_statistics'] ?? [];
unset($opcache['preload_statistics']);
$pdo = new PDO('sqlite::memory:');

header('Content-Type: application/json');
echo json_encode([
    'php_version' => PHP_VERSION,
    'sapi' => PHP_SAPI,
    'zts' => PHP_ZTS,
    'sqlite_version' => $pdo->query('SELECT sqlite_version()')->fetchColumn(),
    'loaded_ini' => php_ini_loaded_file(),
    'scanned_ini' => php_ini_scanned_files(),
    'extensions' => get_loaded_extensions(),
    'opcache' => $opcache,
    'preload' => [
        'memory_consumption' => $preload['memory_consumption'] ?? null,
        'functions' => count($preload['functions'] ?? []),
        'classes' => count($preload['classes'] ?? []),
        'scripts' => count($preload['scripts'] ?? []),
    ],
    'ini' => array_map(static fn (array $v) => $v['local_value'], ini_get_all(null, true)),
], JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_PARTIAL_OUTPUT_ON_ERROR | JSON_INVALID_UTF8_SUBSTITUTE)
    ?: json_encode(['json_error' => json_last_error_msg()]);
