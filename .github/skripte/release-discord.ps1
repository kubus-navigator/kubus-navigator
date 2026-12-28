# Schreibt eine veröffentlichte Version in zwei Discord-Kanäle: den deutschen Teil des Release-Texts in den deutschen, den englischen in den englischen.
# Aufgerufen von .github/workflows/release-discord.yml. Ohne -Senden ist es ein Probelauf: Der Text steht nur im Protokoll.
# Eingaben kommen aus Umgebungsvariablen, nie aus der Befehlszeile. So kann ein Release-Text keine Befehle einschleusen:
#   MARKE (v1.2.0), TEXT (Release-Text), KN_WEBHOOK_DE, KN_WEBHOOK_EN
param([switch]$Senden, [switch]$Test) # -Test: nur zum Prüfen, dann gelten nur Adressen auf diesem PC
$ErrorActionPreference = 'Stop'; $u8 = New-Object Text.UTF8Encoding $false

$marke = "$env:MARKE".Trim(); if ($marke -notmatch '^v(\d+\.\d+\.\d+)$') { 'Die Marke der Version muss so aussehen: v1.2.0'; exit 1 }; $name = $Matches[1]
$text = "$env:TEXT".Replace("`r", ''); $teile = @([regex]::Split($text, '(?m)^---\s*$') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($teile.Count -ne 2 -or $teile[0] -notmatch '(?m)^## Neu in ' -or $teile[1] -notmatch '(?m)^## New in ') { 'Der Release-Text braucht zwei Teile, getrennt durch eine Zeile mit ---. Der erste beginnt mit "## Neu in", der zweite mit "## New in".'; exit 1 }

$sprachen = @(
  [pscustomobject]@{kurz = 'de'; wort = 'Deutsch'; ziel = "$env:KN_WEBHOOK_DE".Trim(); titel = "Neu in $name"; weiter = 'Weiterlesen auf GitHub'; text = $teile[0]},
  [pscustomobject]@{kurz = 'en'; wort = 'Englisch'; ziel = "$env:KN_WEBHOOK_EN".Trim(); titel = "What's new in $name"; weiter = 'Read more on GitHub'; text = $teile[1]})
$muster = $(if ($Test) { '^http://127\.0\.0\.1:\d+/[A-Za-z0-9/_-]+\z' } else { '^https://(discord|discordapp)\.com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+\z' })
$seite = "https://github.com/kubus-navigator/kubus-navigator/releases/tag/$marke"

function Get-Beitrag($s) {
  $t = [regex]::Replace($s.text, '^## [^\n]*\n+', '') # die Überschrift steht schon im Titel
  # Discord erlaubt 4096 Zeichen. Zu lange Texte enden am letzten vollständigen Absatz
  if ($t.Length -gt 3900) { $t = $t.Substring(0, 3900); $k = $t.LastIndexOf("`n"); if ($k -gt 1000) { $t = $t.Substring(0, $k) }; $t = $t.TrimEnd() + "`n`n[$($s.weiter)]($seite)" }
  # allowed_mentions leer: Der Beitrag kann niemanden anpingen
  @{username = 'Kubus Navigator News'; embeds = @(@{title = $s.titel; url = $seite; description = $t; color = 0x38BDF8}); allowed_mentions = @{parse = @()}}
}

$fehler = 0; $gesendet = 0
if ($Senden -and $sprachen[0].ziel -and $sprachen[0].ziel -ceq $sprachen[1].ziel) { 'Für beide Sprachen ist dieselbe Adresse hinterlegt. Es wurde nichts gesendet.'; exit 1 }
foreach ($s in $sprachen) {
  $b = Get-Beitrag $s
  if (-not $Senden) { "=== $($s.wort): $($s.titel) (Probelauf, nichts gesendet)"; $b.embeds[0].description; ''; continue }
  if (-not $s.ziel) { "$($s.wort): übersprungen, das Secret KN_WEBHOOK_$($s.kurz.ToUpper()) fehlt noch."; continue }
  if ($s.ziel -notmatch $muster) { "$($s.wort): Das Secret KN_WEBHOOK_$($s.kurz.ToUpper()) enthält keine gültige Webhook-Adresse."; $fehler++; continue }
  $json = $u8.GetBytes((ConvertTo-Json $b -Depth 6 -Compress)); $fertig = $false
  for ($versuch = 1; $versuch -le 3 -and -not $fertig; $versuch++) {
    $code = 0; $warte = 5
    try { $a = Invoke-WebRequest -Uri "$($s.ziel)?wait=true" -Method Post -Body $json -ContentType 'application/json; charset=utf-8' -UseBasicParsing -TimeoutSec 30; $code = [int]$a.StatusCode }
    catch { if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode } } # Fehlertext nie ausgeben, er kann die Adresse enthalten
    if ($code -ge 200 -and $code -le 299) { "$($s.wort): Version $name gesendet."; $fertig = $true; $gesendet++ }
    # Nur bei „zu viele Anfragen“ und Serverfehlern noch einmal. Ohne Antwort nicht: Der Beitrag könnte schon da sein
    elseif (($code -eq 429 -or $code -ge 500) -and $versuch -lt 3) { Start-Sleep -Seconds $(if ($Test) { 0 } else { $warte * $versuch }) }
    else { "$($s.wort): nicht gesendet (Fehler $code)."; $fehler++; break }
  }
}
if ($fehler -and $gesendet) { 'Achtung: Ein Kanal hat den Beitrag schon. Diesen Lauf nicht wiederholen, sonst steht er dort doppelt. Den fehlenden Beitrag von Hand einstellen.' }
if ($fehler) { exit 1 }
exit 0
