<?php
header('Content-Type: text/plain; charset=utf-8');

$dbHost = '10.0.50.10';
$dbPort = 5432;
$sock = @fsockopen($dbHost, $dbPort, $errno, $errstr, 2);

echo "E-commerce Backend (lan_app) - ONLINE\n";
echo "Interface web (eth0): " . ($_SERVER['SERVER_ADDR'] ?? 'N/A') . "\n";

if ($sock) {
    fclose($sock);
    echo "Conexao com Banco de Dados ($dbHost:$dbPort via eth1): OK\n";
} else {
    http_response_code(503);
    echo "Conexao com Banco de Dados ($dbHost:$dbPort via eth1): FALHA ($errstr)\n";
}
