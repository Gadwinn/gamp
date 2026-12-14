<?php
// Page d'accueil de gamp (http://localhost/), livrée et mise à jour avec gamp : ne pas la modifier ici.
// Pour la remplacer : créer www/index.php ou www/index.html.
// Données : home.json, écrit par gamp à chaque génération de la configuration d'Apache.
// Compatible PHP 5.6 : la page tourne avec la branche PHP par défaut, quelle qu'elle soit.

if (isset($_GET['phpinfo'])) {
    phpinfo();
    exit;
}

$data = array();
$file = getenv('GAMP_HOME_DATA');
if ($file && is_file($file)) {
    $json = json_decode(file_get_contents($file), true);
    if (is_array($json)) $data = $json;
}

function h($s) { return htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8'); }
function v($a, $k, $d = null) { return is_array($a) && isset($a[$k]) ? $a[$k] : $d; }
function url($scheme, $host, $port) {
    $std = $scheme === 'https' ? 443 : 80;
    return $scheme . '://' . $host . ($port && $port != $std ? ':' . $port : '') . '/';
}
function listening($port) {
    if (!$port) return false;
    $s = @fsockopen('127.0.0.1', (int) $port, $errno, $errstr, 0.3);
    if ($s) { fclose($s); return true; }
    return false;
}

$apache = v($data, 'apache', array());
$php = v($data, 'php', array());
$mariadb = v($data, 'mariadb');
$mailpit = v($data, 'mailpit');
$httpPort = v($apache, 'httpPort', isset($_SERVER['SERVER_PORT']) ? $_SERVER['SERVER_PORT'] : 80);
$httpsPort = v($apache, 'httpsPort');
$www = v($data, 'www', $_SERVER['DOCUMENT_ROOT']);
$phpDefault = v($php, 'default');

// Sites : ceux connus de gamp (hôte, branche, sous-dossier), plus les dossiers créés depuis la dernière génération
$sites = array();
foreach (v($data, 'sites', array()) as $s) {
    if (is_dir($www . DIRECTORY_SEPARATOR . $s['name'])) $sites[$s['name']] = $s + array('new' => false);
}
$names = @scandir($www);
foreach ($names ? $names : array() as $name) {
    if ($name === '' || $name[0] === '.' || isset($sites[$name]) || !is_dir($www . DIRECTORY_SEPARATOR . $name)) continue;
    $host = strtolower($name);
    if (!preg_match('/^[a-z0-9]([a-z0-9_-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9_-]*[a-z0-9])?)*$/', $host)) continue;
    $sites[$name] = array('name' => $name, 'host' => $host . '.localhost', 'php' => null, 'root' => null, 'new' => true);
}
uksort($sites, 'strcasecmp');

$tools = array();
foreach ($sites as $s) {
    if (preg_match('/phpmyadmin|adminer/i', $s['name'])) $tools[] = array('name' => $s['name'], 'url' => url('http', $s['host'], $httpPort));
}
$files = @glob($www . '/adminer*.php');
foreach ($files ? $files : array() as $f) {
    $tools[] = array('name' => basename($f), 'url' => '/' . rawurlencode(basename($f)));
}

$services = array();
$services[] = array('Apache', v($apache, 'version'), 'HTTP ' . $httpPort . ($httpsPort ? ', HTTPS ' . $httpsPort : ''), true, null);
$services[] = array('PHP', PHP_VERSION, 'branche par défaut ' . ($phpDefault ? $phpDefault : '?'), true, array('phpinfo', '?phpinfo'));
if ($mariadb) {
    $services[] = array('MariaDB', v($mariadb, 'version'), '127.0.0.1:' . v($mariadb, 'port'), listening(v($mariadb, 'port')), null);
}
if ($mailpit) {
    $up = listening(v($mailpit, 'httpPort'));
    $services[] = array('Mailpit', v($mailpit, 'version'), 'SMTP 127.0.0.1:' . v($mailpit, 'smtpPort'), $up,
        $up ? array('boîte de réception', url('http', 'localhost', v($mailpit, 'httpPort'))) : null);
}
?><!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>gamp</title>
<style>
:root { color-scheme: light dark; --bg: #f6f7f9; --card: #fff; --text: #1d2430; --muted: #667085; --line: #e4e7ec; --accent: #2563eb; --ok: #16a34a; --off: #9ca3af; }
@media (prefers-color-scheme: dark) { :root { --bg: #111418; --card: #1a1f26; --text: #e6e9ee; --muted: #98a2b3; --line: #2a313b; --accent: #6ea8fe; --off: #5b6472; } }
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--text); font: 15px/1.5 system-ui, "Segoe UI", sans-serif; }
main { max-width: 960px; margin: 0 auto; padding: 32px 20px 48px; }
header { display: flex; align-items: baseline; gap: 12px; margin-bottom: 24px; }
h1 { margin: 0; font-size: 28px; letter-spacing: -.02em; }
h2 { font-size: 13px; text-transform: uppercase; letter-spacing: .06em; color: var(--muted); margin: 28px 0 10px; }
.muted { color: var(--muted); }
section { background: var(--card); border: 1px solid var(--line); border-radius: 10px; overflow: hidden; }
table { width: 100%; border-collapse: collapse; }
td, th { padding: 9px 14px; text-align: left; border-top: 1px solid var(--line); vertical-align: top; }
tr:first-child td, th { border-top: 0; }
th { font-weight: 600; font-size: 13px; color: var(--muted); border-bottom: 1px solid var(--line); }
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
.dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; background: var(--off); margin-right: 8px; }
.dot.on { background: var(--ok); }
.tag { font-size: 12px; color: var(--muted); border: 1px solid var(--line); border-radius: 4px; padding: 0 5px; margin-left: 6px; }
.links a + a { margin-left: 12px; }
.empty { padding: 14px; }
footer { margin-top: 28px; font-size: 13px; }
code { font: 13px ui-monospace, Consolas, monospace; }
</style>
</head>
<body>
<main>
<header>
    <h1>gamp</h1>
    <span class="muted"><?= h(v($data, 'gamp', '')) ?></span>
</header>

<h2>Sites</h2>
<section>
<?php if (!$sites): ?>
    <div class="empty muted">Aucun site : créer un dossier dans <code><?= h($www) ?></code>, il sera servi en <code>http://&lt;dossier&gt;.localhost</code>.</div>
<?php else: ?>
    <table>
        <tr><th>Site</th><th>Adresses</th><th>PHP</th></tr>
<?php foreach ($sites as $s): ?>
        <tr>
            <td><?= h($s['name']) ?><?php if ($s['root']): ?><span class="tag"><?= h($s['root']) ?></span><?php endif ?></td>
            <td class="links">
                <a href="<?= h(url('http', $s['host'], $httpPort)) ?>"><?= h(url('http', $s['host'], $httpPort)) ?></a>
<?php if ($httpsPort && !$s['new']): ?>
                <a href="<?= h(url('https', $s['host'], $httpsPort)) ?>">https</a>
<?php elseif ($httpsPort): ?>
                <span class="tag">HTTPS après gamp apache restart</span>
<?php endif ?>
            </td>
            <td><?= h($s['php'] ? $s['php'] : $phpDefault) ?><?php if (!$s['php']): ?> <span class="muted">(défaut)</span><?php endif ?></td>
        </tr>
<?php endforeach ?>
    </table>
<?php endif ?>
</section>

<?php if ($tools): ?>
<h2>Outils</h2>
<section>
    <table>
<?php foreach ($tools as $t): ?>
        <tr><td><a href="<?= h($t['url']) ?>"><?= h($t['name']) ?></a></td></tr>
<?php endforeach ?>
    </table>
</section>
<?php endif ?>

<h2>Services</h2>
<section>
    <table>
<?php foreach ($services as $s): ?>
        <tr>
            <td><span class="dot<?= $s[3] ? ' on' : '' ?>"></span><?= h($s[0]) ?></td>
            <td><?= h($s[1]) ?></td>
            <td class="muted"><?= h($s[2]) ?><?= $s[3] ? '' : ' (arrêté)' ?></td>
            <td><?php if ($s[4]): ?><a href="<?= h($s[4][1]) ?>"><?= h($s[4][0]) ?></a><?php endif ?></td>
        </tr>
<?php endforeach ?>
    </table>
</section>

<?php if (count(v($php, 'branches', array())) > 1): ?>
<h2>Branches PHP</h2>
<section>
    <table>
<?php foreach (v($php, 'branches', array()) as $b): ?>
        <tr><td><?= h($b['branch']) ?><?php if ($b['branch'] === $phpDefault): ?> <span class="muted">(défaut)</span><?php endif ?></td><td><?= h($b['version']) ?></td></tr>
<?php endforeach ?>
    </table>
</section>
<?php endif ?>

<footer class="muted">
    Page de gamp. Pour la remplacer : créer <code>index.php</code> ou <code>index.html</code> dans <code><?= h($www) ?></code>.
    État complet : <code>gamp status</code>.
</footer>
</main>
</body>
</html>
