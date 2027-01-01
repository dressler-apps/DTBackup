-- DTBackup: sichert DEVONthink-Datenbanken als ZIP-Archive.
-- Eigenständige Fassung für die DTBackup-Manager-App, Copyright (c) 2026 dressler-apps.
--
-- Einstellungen: defaults-Domain com.DTBackup.devonthink.backup (schreibt die App)
-- Steuerung über Umgebungsvariablen:
--   DTBACKUP_LIST_ONLY=1         nur geöffnete Datenbanken ausgeben (Name@@DTSEP@@Pfad)
--   DTBACKUP_MANUAL_RUN=1        Lauf aus der App: Export nur bei DTBACKUP_FORCE_EXPORT
--   DTBACKUP_FORCE_EXPORT=1      Ordnerstruktur mit exportieren
--   DTBACKUP_EXPORT_ONLY=1       nur die Ordnerstruktur exportieren
--   DTBACKUP_SELECTED_DATABASES  Pfade, eine Datenbank je Zeile
--   DTBACKUP_RESUME=JJJJ-MM-TT   diesen Stand fortsetzen: nur nachholen, was fehlt
--   DTBACKUP_DOMAIN, DTBACKUP_LOG, DTBACKUP_STATUS, DTBACKUP_SKIP_INBOX   nur für Tests
--
-- Ergebnis für andere Programme: ~/Library/Application Support/DTBackup/status.json

property pTimeout : 21600

-- Zustand der Statusdatei; wird bei jedem Lauf zurückgesetzt
property pStatusFile : ""
property pStart : ""
property pLastSuccess : ""
property pValidDays : 8
property pWarnings : 0
property pFailReason : ""
property pErrors : 0
property pProgress : 0.0
property pLastWrite : missing value
-- Je Datenbank für die Statusdatei: Name, Anteil an der Gesamtgröße, Arbeitsschritt
property pNames : {}
property pShares : {}
property pSteps : {}
-- Fehlerarten für die Meldung (ohne Namen und Pfade)
property pMoveErrors : 0
property pArchiveErrors : 0
property pVerifyErrors : 0
property pExportErrors : 0
property pCheckErrors : 0

-- Liest alle Metadaten einer Datenbank gesammelt (JavaScript) und schreibt sie als JSON.
-- Bewusst ohne doppelte Anführungszeichen und Backslashes (AppleScript-Zeichenkette).
property pMetadataJS : "
ObjC.import('Foundation');
function run(argv) {
  const dbPath = argv[0], target = argv[1], dt = Application('DEVONthink');
  let db = null;
  for (const d of dt.databases()) { if (d.path() === dbPath) db = d; }
  if (!db && dt.inbox.path() === dbPath) { db = dt.inbox; }
  if (!db) { throw new Error('Datenbank nicht mehr geöffnet'); }
  const c = db.contents;
  const get = function (p) { return c[p](); };
  const uuid = get('uuid'), name = get('name'), folder = get('location'), path = get('path'),
    tags = get('tags'), comment = get('comment'), url = get('url'), created = get('creationDate'),
    modified = get('modificationDate'), added = get('additionDate'), label = get('label'),
    flag = get('flag'), aliases = get('aliases'), type = get('recordType'), size = get('size'),
    custom = get('customMetaData');
  const root = dbPath.substring(0, dbPath.lastIndexOf('/') + 1);
  const records = uuid.map(function (id, i) {
    const fields = {};
    for (const k in (custom[i] || {})) { fields[k.indexOf('md') === 0 ? k.substring(2) : k] = custom[i][k]; }
    const file = path[i] || '';
    return { uuid: id, typ: type[i], name: name[i], ordner: folder[i],
      datei: file.indexOf(root) === 0 ? file.substring(root.length) : file,
      tags: tags[i], kommentar: comment[i], url: url[i], erstellt: created[i], geaendert: modified[i],
      hinzugefuegt: added[i], etikett: label[i], markiert: flag[i], aliase: aliases[i], groesse: size[i], felder: fields };
  });
  const json = JSON.stringify({ version: 1, datenbank: db.name(), eintraege: records }, null, 1);
  if (!$(json).writeToFileAtomicallyEncodingError(target, true, $.NSUTF8StringEncoding, null)) throw new Error('Schreiben fehlgeschlagen');
}
"

-- Inhaltsverzeichnis eines Stands; ein zweiter Lauf am selben Tag ergänzt es.
-- argv: Zielordner, Datum, vollständig, Fehlerzahl, dann je Datenbank eine Zeile (Tab-getrennt):
-- Name, Archiv, Export, Metadaten, Prüfung
property pContentsJS : "
ObjC.import('Foundation');
function run(argv) {
  const dir = argv[0], file = dir + '/inhalt.json', fm = $.NSFileManager.defaultManager;
  const exists = function (leaf) { return leaf && fm.fileExistsAtPath(dir + '/' + leaf) ? leaf : null; };
  let data = { datenbanken: [] };
  const old = $.NSString.stringWithContentsOfFileEncodingError(file, $.NSUTF8StringEncoding, null);
  if (!old.isNil()) { try { data = JSON.parse(old.js); } catch (e) {} }
  data.schlussgeprueft = argv[4] === 'true';
  for (const line of argv.slice(5)) {
    const p = line.split(String.fromCharCode(9));
    let db = data.datenbanken.find(function (d) { return d.name === p[0]; });
    if (!db) { db = { name: p[0] }; data.datenbanken.push(db); }
    if (exists(p[1])) { db.archiv = p[1]; db.geprueft = p[4]; } else if (p[4] && !db.archiv) { db.geprueft = p[4]; }
    if (exists(p[2])) db.export = p[2];
    if (exists(p[3])) {
      db.metadaten = p[3];
      const text = $.NSString.stringWithContentsOfFileEncodingError(dir + '/' + p[3], $.NSUTF8StringEncoding, null);
      const all = JSON.parse(text.js).eintraege;
      db.eintraege = all.length;
      db.mitTags = all.filter(function (e) { return e.tags && e.tags.length; }).length;
      db.mitKommentar = all.filter(function (e) { return e.kommentar; }).length;
      db.mitFeldern = all.filter(function (e) { return Object.keys(e.felder).length; }).length;
    }
  }
  data.version = 1;
  data.datum = argv[1];
  data.vollstaendig = data.vollstaendig === true || argv[2] === '1';
  data.fehler = Number(argv[3]);
  data.einstellungen = exists('DEVONthink-Einstellungen.zip') !== null;
  $(JSON.stringify(data, null, 1)).writeToFileAtomicallyEncodingError(file, true, $.NSUTF8StringEncoding, null);
}
"

on run
	if my env("DTBACKUP_LIST_ONLY", "") is "1" then return my listDatabases()
	set pStart to ""
	set pWarnings to 0
	set pFailReason to ""
	set pErrors to 0
	set pProgress to 0.0
	set pLastWrite to missing value
	set pNames to {}
	set pShares to {}
	set pSteps to {}
	set pMoveErrors to 0
	set pArchiveErrors to 0
	set pVerifyErrors to 0
	set pExportErrors to 0
	set pCheckErrors to 0
	try
		return my backup()
	on error errText number errNumber
		if pFailReason is "" then
			-- Fehlertext kann Namen und Pfade enthalten, deshalb nur die Nummer
			set pFailReason to "Unerwarteter Fehler (Nr. " & errNumber & ")"
			set pErrors to 1
			try
				my writeLog(my logPath(), "KRITISCHER FEHLER: " & errText & " (" & errNumber & ")")
				my writeLog(my logPath(), "=== Backup fehlgeschlagen ===")
			end try
		end if
		my writeStatus("fehler", pFailReason, pErrors, true)
		error errText number errNumber
	end try
end run

on backup()
	set domain to my env("DTBACKUP_DOMAIN", "com.DTBackup.devonthink.backup")
	set home to POSIX path of (path to home folder)
	set logFile to my logPath()
	do shell script "mkdir -p \"$(dirname " & quoted form of logFile & ")\""

	set backupRoot to my trimSlash(my pref(domain, "backupPath", home & "DEVONthink Backups"))
	set tempRoot to my trimSlash(my pref(domain, "tempPath", home & "Library/Caches/DTBackup"))
	set keepCount to my asNumber(my pref(domain, "maxBackups", "4"), 4)
	set exportEvery to my asNumber(my pref(domain, "exportInterval", "0"), 0)
	set runCount to my asNumber(my pref(domain, "backupRunCount", "0"), 0)
	set throttle to (my pref(domain, "diskThrottleEnabled", "0") is in {"1", "true", "YES"})

	set exportOnly to (my env("DTBACKUP_EXPORT_ONLY", "") is "1")
	if exportOnly or my env("DTBACKUP_FORCE_EXPORT", "") is "1" then
		set doExport to true
	else if my env("DTBACKUP_MANUAL_RUN", "") is "1" then
		set doExport to false
	else
		set doExport to (exportEvery > 0 and (runCount mod exportEvery) = 0)
	end if

	my writeLog(logFile, "=== Backup gestartet ===")
	my startStatus()

	repeat with folderPath in {backupRoot, tempRoot}
		if not my volumeAvailable(folderPath as text) then
			my writeLog(logFile, "KRITISCHER FEHLER: Laufwerk nicht eingehängt: " & folderPath)
			set label to "Backup-Ziellaufwerk"
			if (folderPath as text) is tempRoot then set label to "Temp-Laufwerk"
			return my fail(logFile, "Laufwerk fehlt: " & folderPath, label & " nicht eingehängt")
		end if
	end repeat

	set resumeDate to my env("DTBACKUP_RESUME", "")
	set resuming to (resumeDate is not "")
	if resuming then
		set today to resumeDate
	else
		set today to do shell script "date +%Y-%m-%d"
	end if
	-- Beim Fortsetzen gilt, ob der abgebrochene Lauf den Dateiexport wollte
	if resuming then
		if my pref(domain, "lastRunExport", "0") is "1" then set doExport to true
	else
		do shell script "defaults write " & quoted form of domain & " lastRunExport -int " & (doExport as integer)
	end if

	set workDir to tempRoot & "/devonthink-backup-" & today
	set targetDir to backupRoot & "/" & today
	try
		do shell script "mkdir -p " & quoted form of workDir & " " & quoted form of targetDir
	on error errText
		my writeLog(logFile, "KRITISCHER FEHLER: Ordner nicht anlegbar: " & errText)
		return my fail(logFile, "Ordner nicht anlegbar", "Ordner nicht anlegbar")
	end try

	if not my startDEVONthink() then
		my writeLog(logFile, "KRITISCHER FEHLER: DEVONthink antwortet nicht")
		return my fail(logFile, "DEVONthink antwortet nicht", "DEVONthink antwortet nicht")
	end if

	set selection_ to my env("DTBACKUP_SELECTED_DATABASES", "")
	set wanted to {}
	if selection_ is not "" then set wanted to paragraphs of selection_

	-- Datenbanken öffnen: die gewählten, sonst alle auf diesem Mac
	if (count of wanted) > 0 then
		set candidates to wanted
	else
		set candidates to my findDatabaseFiles(backupRoot, tempRoot)
	end if
	repeat with p in candidates
		my openIfNeeded(logFile, p as text)
	end repeat

	set jobs to my collectJobs(wanted)
	set total to count of jobs
	my writeLog(logFile, "Datenbanken gefunden: " & total)
	if total = 0 then return my fail(logFile, "Keine Datenbank zu sichern", "Keine Datenbank zu sichern")
	set weights to {}
	set totalWeight to 0
	repeat with job in jobs
		set sizeKB to do shell script "du -sk " & quoted form of (dbPath of job) & " 2>/dev/null | cut -f1"
		if sizeKB is "" then set sizeKB to "0"
		set w to my asNumber(sizeKB, 0)
		if w < 1 then set w to 1
		set end of weights to w
		set totalWeight to totalWeight + w
		my writeLog(logFile, "DB-Größe: " & (dbName of job) & " = " & sizeKB & " KB")
	end repeat

	repeat with i from 1 to total
		set end of pNames to dbName of item i of jobs
		set end of pShares to (item i of weights) / totalWeight
		set end of pSteps to "wartet"
	end repeat
	my writeStatus("laeuft", "Sicherung läuft", 0, false)

	if throttle then my setThrottle(true)
	set errorCount to 0
	set skippedCount to 0
	set archived to {}
	set exported to {}
	set usedNames to {}
	set reports to {}
	set passwordText to my keychainPassword()
	set moved to 0

	-- Fortschritt nach Datenbankgröße, der Rest für die Begleitdaten
	set doneWeight to 0
	set jobIndex to 0
	if resuming then my writeLog(logFile, "Setze den Stand " & today & " fort")
	repeat with job in jobs
		set jobIndex to jobIndex + 1
		set w to item jobIndex of weights
		set theName to dbName of job
		set fileName to my uniqueName(my safeName(theName), usedNames)
		set end of usedNames to fileName
		set archiveLeaf to ""
		set exportLeaf to ""
		set sourceBefore to my sourceCount(dbPath of job)
		set exportCount to 0
		set checkResult to ""
		set errorsBefore to errorCount

		set haveArchive to false
		set haveExport to false
		if resuming then
			set haveArchive to my alreadyDone(logFile, workDir, targetDir, fileName & ".zip")
			set haveExport to my alreadyDone(logFile, workDir, targetDir, fileName & " Struktur.zip")
		end if

		if not exportOnly and haveArchive then
			set archiveLeaf to fileName & ".zip"
			set checkResult to "ok"
			set end of archived to targetDir & "/" & archiveLeaf
			set moved to moved + 1
			my writeLog(logFile, "Archiviert: " & theName)
		else if not exportOnly then
			if (dbEncrypted of job) and passwordText is "" then
				my writeLog(logFile, "ÜBERSPRUNGEN: Verschlüsselt, aber kein Passwort hinterlegt: " & theName)
				set errorCount to errorCount + 1
				set skippedCount to skippedCount + 1
				set checkResult to "übersprungen"
			else
				set suffix to ""
				my writeLog(logFile, "Verifiziere: " & theName)
				my requireDatabase(logFile, job)
				my setStep(jobIndex, "pruefen")
				set problems to my verifyDatabase(dbUUID of job)
				set checkResult to "ok"
				if problems is not 0 then
					my writeLog(logFile, "KRITISCHER FEHLER: Verifikation fehlgeschlagen (" & theName & ", Code " & problems & ")")
					set errorCount to errorCount + 1
					set suffix to " (Prüffehler)"
					set checkResult to "fehler"
				else
					my writeLog(logFile, "Optimiere: " & theName)
					my progress(0.7 * (doneWeight + w * 0.15) / totalWeight)
					if not my optimizeDatabase(dbUUID of job) then my writeLog(logFile, "WARNUNG: Optimieren nicht möglich: " & theName)
				end if
				my progress(0.7 * (doneWeight + w * 0.25) / totalWeight)
				my writeLog(logFile, "Archiviere: " & theName)
				my setStep(jobIndex, "archivieren")
				set zipPath to workDir & "/" & fileName & suffix & ".zip"
				set compressed to my compressDatabase(dbUUID of job, zipPath, dbEncrypted of job, passwordText)
				-- Ging das Laufwerk währenddessen verloren, darf das Archiv nicht ans Ziel
				my requireDatabase(logFile, job)
				if compressed then
					set end of archived to zipPath
					my markReady(zipPath)
					set archiveLeaf to fileName & suffix & ".zip"
					-- Sofort ans Ziel, damit sich im Temp-Ordner nichts ansammelt
					if my moveToTarget(logFile, zipPath, targetDir) then
						set moved to moved + 1
						if moved = 1 then my markPartial(targetDir, today)
					else
						set errorCount to errorCount + 1
					end if
					my writeLog(logFile, "Archiviert: " & theName)
				else
					my writeLog(logFile, "KRITISCHER FEHLER: Archivierung fehlgeschlagen: " & theName)
					set errorCount to errorCount + 1
				end if
			end if
		end if

		if doExport and haveExport then
			set exportLeaf to fileName & " Struktur.zip"
			set moved to moved + 1
			my writeLog(logFile, "Export erstellt: " & theName)
		else if doExport then
			my requireDatabase(logFile, job)
			if not exportOnly then my progress(0.7 * (doneWeight + w * 0.7) / totalWeight)
			try
				my setStep(jobIndex, "export")
				my writeLog(logFile, "Exportiere Ordnerstruktur: " & theName)
				set folderPath to workDir & "/" & fileName & " Struktur"
				my exportDatabase(dbUUID of job, folderPath)
				if not my databaseAvailable(job) then error "Datenbank während des Exports nicht mehr erreichbar"
				my writeLog(logFile, "Zippe Export: " & theName)
				set exportCount to (do shell script "find " & quoted form of folderPath & " -type f ! -name .DS_Store ! -name '._*' | wc -l") as integer
				set zipPath to folderPath & ".zip"
				do shell script "ditto -c -k --keepParent " & quoted form of folderPath & " " & quoted form of zipPath
				set end of exported to zipPath
				my markReady(zipPath)
				set exportLeaf to fileName & " Struktur.zip"
				my writeLog(logFile, "Export erstellt: " & theName)
				try
					do shell script "chflags -R nouchg " & quoted form of folderPath & "; chmod -R u+w " & quoted form of folderPath & "; rm -rf " & quoted form of folderPath
				on error
					my writeLog(logFile, "WARNUNG: Temporärer Export-Ordner konnte nicht gelöscht werden (" & theName & ")")
				end try
				if my moveToTarget(logFile, zipPath, targetDir) then
					set moved to moved + 1
					if moved = 1 then my markPartial(targetDir, today)
				else
					set errorCount to errorCount + 1
				end if
			on error errText
				my writeLog(logFile, "KRITISCHER FEHLER: Export fehlgeschlagen für " & theName & ": " & errText)
				set errorCount to errorCount + 1
			end try
		end if

		set doneWeight to doneWeight + w
		if checkResult is "übersprungen" then
			my setStep(jobIndex, "uebersprungen")
		else if errorCount > errorsBefore then
			my setStep(jobIndex, "fehler")
		else
			my setStep(jobIndex, "fertig")
		end if
		my progress(0.7 * doneWeight / totalWeight)
		set end of reports to {dbName:theName, dbPath:dbPath of job, dbUUID:dbUUID of job, wantExport:doExport, fileCount:sourceBefore, exportFiles:exportCount, leaf:fileName, secret:dbEncrypted of job, archiveLeaf:archiveLeaf, exportLeaf:exportLeaf, checkResult:checkResult}
	end repeat

	if throttle then my setThrottle(false)

	if moved > 0 then my writeLog(logFile, "Backups verschoben nach: " & targetDir)

	-- Begleitdaten: Einstellungen, Metadaten je Datenbank, Inhaltsverzeichnis
	if moved > 0 then
		if not exportOnly then my backupSettings(logFile, workDir, targetDir)
		set lineList to {}
		repeat with r in reports
			set metaLeaf to ""
			-- Verschlüsselte Datenbanken: Metadaten nicht unverschlüsselt ablegen
			if not (secret of r) then
				try
					my writeLog(logFile, "Lese Metadaten: " & (dbName of r))
					set metaLeaf to (leaf of r) & ".metadaten.json"
					with timeout of pTimeout seconds
						run script pMetadataJS in "JavaScript" with parameters {dbPath of r, targetDir & "/" & metaLeaf}
					end timeout
					-- Fehler aus dem JavaScript-Teil kommen nicht immer an
					do shell script "test -s " & quoted form of (targetDir & "/" & metaLeaf)
				on error errText
					set metaLeaf to ""
					my writeLog(logFile, "WARNUNG: Metadaten nicht lesbar: " & (dbName of r) & " (" & errText & ")")
				end try
			end if
			set end of lineList to (dbName of r) & tab & (archiveLeaf of r) & tab & (exportLeaf of r) & tab & metaLeaf & tab & (checkResult of r)
		end repeat
		-- Schlussprüfung: erst danach gilt der Lauf als gelungen
		set checkFailures to my finalCheck(logFile, workDir, targetDir, reports, exportOnly, passwordText)
		set errorCount to errorCount + checkFailures
		set isComplete to "0"
		if errorCount = 0 and (count of wanted) = 0 and not exportOnly then set isComplete to "1"
		try
			run script pContentsJS in "JavaScript" with parameters ({targetDir, today, isComplete, errorCount as text, (checkFailures is 0) as text} & lineList)
		on error errText
			my writeLog(logFile, "WARNUNG: Inhaltsverzeichnis nicht geschrieben (" & errText & ")")
		end try
	end if

	do shell script "rm -f " & quoted form of workDir & "/*.fertig; rmdir " & quoted form of workDir & " 2>/dev/null; rmdir " & quoted form of targetDir & " 2>/dev/null; true"

	if not exportOnly then do shell script "defaults write " & quoted form of domain & " backupRunCount -int " & (runCount + 1)

	-- Alte Stände nur nach einem vollständigen, fehlerfreien Lauf entfernen
	if errorCount = 0 and (count of wanted) = 0 and (count of archived) > 0 and keepCount > 0 then
		my rotate(logFile, backupRoot, keepCount)
	end if

	-- Nur ein Lauf über alle Datenbanken mit Archiven zählt als vollständige Sicherung
	set isFull to (not exportOnly) and (count of wanted) = 0
	set realErrors to errorCount - skippedCount
	set summary to (moved as text) & " Datei(en) gesichert und geprüft"

	if errorCount > 0 or moved = 0 then
		if realErrors = 0 and moved > 0 then
			set pWarnings to pWarnings + skippedCount
			my writeStatus("warnung", summary & ", " & skippedCount & " Datenbank(en) übersprungen", 0, isFull)
			set pFailReason to "-"
		end if
		set reason to my errorSummary(errorCount, skippedCount)
		if pFailReason is "-" then
			my writeLog(logFile, "=== Backup fehlgeschlagen ===")
			my notify("Backup unvollständig: " & reason)
			return "WARNUNG"
		end if
		set realErrors to errorCount
		if realErrors = 0 then set realErrors to 1
		set statusText to reason
		if errorCount = 0 then set statusText to "Keine Datei am Ziel abgelegt"
		set pErrors to realErrors
		return my fail(logFile, reason, statusText)
	end if
	my writeLog(logFile, "=== Backup abgeschlossen ===")
	if pWarnings > 0 then
		my writeStatus("warnung", summary & ", " & pWarnings & " Warnung(en)", 0, isFull)
	else
		my writeStatus("ok", summary, 0, isFull)
	end if
	my notify("Backup abgeschlossen: " & moved & " Datei(en)")
	return "OK"
end backup

-- Schlussprüfung --------------------------------------------------------

-- Anzahl der Dokumentdateien einer Datenbank auf der Platte
on sourceCount(dbFile)
	try
		return (do shell script "find " & quoted form of (dbFile & "/Files.noindex") & " -type f ! -name .DS_Store ! -name '._*' | wc -l") as integer
	on error
		return 0
	end try
end sourceCount

-- Liest jede Datei vom Ziel vollständig zurück (Prüfsummen), vergleicht Datei- und
-- Eintragszahlen mit dem Original. Gibt die Anzahl der Fehler zurück.
on finalCheck(logFile, workDir, targetDir, reports, exportOnly, passwordText)
	set failures to 0
	set todo to {}
	repeat with r in reports
		if not exportOnly then
			if (archiveLeaf of r) is "" then
				if (checkResult of r) is not "übersprungen" then
					my writeLog(logFile, "KRITISCHER FEHLER: Schlussprüfung: Datenbank-Archiv fehlt: " & (dbName of r))
					set failures to failures + 1
				end if
			else
				set end of todo to {leaf:archiveLeaf of r, report:contents of r, isDatabase:true}
			end if
		end if
		if wantExport of r then
			if (exportLeaf of r) is "" then
				my writeLog(logFile, "KRITISCHER FEHLER: Schlussprüfung: Dateiexport fehlt: " & (dbName of r))
				set failures to failures + 1
			else
				set end of todo to {leaf:exportLeaf of r, report:contents of r, isDatabase:false}
			end if
		end if
	end repeat
	if not exportOnly then set end of todo to {leaf:"DEVONthink-Einstellungen.zip", report:missing value, isDatabase:false}

	set listFile to workDir & "/pruefliste"
	set done to 0
	repeat with entry in todo
		set leafName to leaf of entry
		set target to targetDir & "/" & leafName
		my writeLog(logFile, "Schlussprüfung: " & leafName)
		set problem to ""
		set pass to ""
		if (report of entry) is not missing value then
			if (secret of report of entry) and passwordText is not "" then set pass to " --passphrase " & quoted form of passwordText
		end if
		try
			with timeout of pTimeout seconds
				do shell script "mkdir -p " & quoted form of workDir & " && export LC_ALL=en_US.UTF-8 && /usr/bin/bsdtar -xvOf -" & pass & " < " & quoted form of target & " > /dev/null 2> " & quoted form of listFile
			end timeout
		on error
			set problem to "Datei am Ziel fehlt oder ist beschädigt"
		end try
		if problem is "" and (isDatabase of entry) then
			set r to report of entry
			set inZip to (do shell script "grep -a '^x ' " & quoted form of listFile & " | grep -a -v -e '^x __MACOSX/' -e '/\\._' -e '/\\.DS_Store' -e '/$' | grep -a -c '/Files\\.noindex/' || true") as integer
			set sourceAfter to my sourceCount(dbPath of r)
			set expected to fileCount of r
			if sourceAfter < expected and sourceAfter > 0 then set expected to sourceAfter
			if expected = 0 then
				set problem to "Original nicht lesbar"
			else if inZip < expected then
				set problem to "nur " & inZip & " von " & expected & " Dokumentdateien enthalten"
			end if
		end if
		if problem is "" and (report of entry) is not missing value and not (isDatabase of entry) then
			set expected to exportFiles of report of entry
			set inZip to (do shell script "grep -a '^x ' " & quoted form of listFile & " | grep -a -v -e '^x __MACOSX/' -e '/\\._' -e '/\\.DS_Store' -e '/$' | wc -l") as integer
			if inZip < expected or inZip = 0 then set problem to "nur " & inZip & " von " & expected & " Dateien enthalten"
		end if
		if problem is not "" then
			my writeLog(logFile, "KRITISCHER FEHLER: Schlussprüfung: " & leafName & " – " & problem)
			set failures to failures + 1
			-- Umbenennen, damit „Fortsetzen“ die Datei neu erstellt
			try
				do shell script "mv -f " & quoted form of target & " " & quoted form of (target & ".defekt")
			end try
		else
			my writeLog(logFile, "Geprüft: " & leafName)
		end if
		set done to done + 1
		my progress(0.72 + 0.27 * done / (count of todo))
	end repeat

	-- Metadaten: richtige Datenbank und vollständig
	repeat with r in reports
		if not (secret of r) then
			set problem to ""
			set metaFile to targetDir & "/" & (leaf of r) & ".metadaten.json"
			try
				set stored to (do shell script "plutil -extract eintraege raw -o - " & quoted form of metaFile) as integer
				set storedName to do shell script "plutil -extract datenbank raw -o - " & quoted form of metaFile
				set db to my databaseFor(dbUUID of r)
				tell application id "DNtp" to set expected to count of contents of db
				if storedName is not (dbName of r) then
					set problem to "gehören zu einer anderen Datenbank"
				else if stored < expected then
					set problem to "nur " & stored & " von " & expected & " Einträgen"
				end if
			on error
				set problem to "fehlen oder sind nicht lesbar"
			end try
			if problem is not "" then
				my writeLog(logFile, "KRITISCHER FEHLER: Schlussprüfung: Metadaten " & (dbName of r) & " – " & problem)
				set failures to failures + 1
			end if
		end if
	end repeat
	do shell script "rm -f " & quoted form of listFile
	if failures = 0 then my writeLog(logFile, "Schlussprüfung bestanden")
	return failures
end finalCheck

-- Statusdatei -----------------------------------------------------------

on errorSummary(errorCount, skippedCount)
	set parts to {}
	if pCheckErrors > 0 then set end of parts to "Schlussprüfung: " & (pCheckErrors as text) & " Fehler"
	if pVerifyErrors > 0 then set end of parts to (pVerifyErrors as text) & " Datenbank(en) mit Prüffehler"
	if pArchiveErrors > 0 then set end of parts to (pArchiveErrors as text) & " Datenbank(en) nicht archiviert"
	if pExportErrors > 0 then set end of parts to (pExportErrors as text) & " Dateiexport(e) nicht erstellt"
	if pMoveErrors > 0 then set end of parts to (pMoveErrors as text) & " Datei(en) nicht ans Ziel kopiert"
	if skippedCount > 0 then set end of parts to (skippedCount as text) & " Datenbank(en) ohne Passwort übersprungen"
	if (count of parts) = 0 then return (errorCount as text) & " Fehler – Protokoll prüfen"
	set AppleScript's text item delimiters to ", "
	set t to parts as text
	set AppleScript's text item delimiters to ""
	return t
end errorSummary

-- Geht nie zurück und schreibt höchstens alle paar Sekunden
on progress(value)
	if value > pProgress then set pProgress to value
	if pLastWrite is not missing value then
		if (current date) - pLastWrite < 3 then return
	end if
	my writeStatus("laeuft", "Sicherung läuft", 0, false)
end progress

-- Ein neuer Arbeitsschritt wird sofort geschrieben
on setStep(i, stepName)
	set item i of pSteps to stepName
	my writeStatus("laeuft", "Sicherung läuft", 0, false)
end setStep

on databasesJSON()
	set q to quote
	set rows to {}
	repeat with i from 1 to count of pNames
		set end of rows to "{" & q & "name" & q & ": " & q & my escaped(item i of pNames) & q & ", " & q & "anteil" & q & ": " & my fraction(item i of pShares) & ", " & q & "schritt" & q & ": " & q & (item i of pSteps) & q & "}"
	end repeat
	set AppleScript's text item delimiters to ", "
	set t to rows as text
	set AppleScript's text item delimiters to ""
	return "[" & t & "]"
end databasesJSON

on escaped(t)
	repeat with pair in {{"\\", "\\\\"}, {quote, "\\" & quote}}
		set AppleScript's text item delimiters to item 1 of pair
		set parts to text items of (t as text)
		set AppleScript's text item delimiters to item 2 of pair
		set t to parts as text
	end repeat
	set AppleScript's text item delimiters to ""
	return t
end escaped

on progressText()
	return my fraction(pProgress)
end progressText

-- Anteil 0 bis 1 als Text mit Punkt, unabhängig von der Spracheinstellung
on fraction(value)
	set p to (round (value * 1000) rounding down)
	if p ≥ 1000 then return "1"
	return "0." & (text 2 thru 4 of ((1000 + p) as text))
end progressText

on logPath()
	return my env("DTBACKUP_LOG", (POSIX path of (path to home folder)) & "Library/Logs/DTBackup/backup.log")
end logPath

on startStatus()
	try
		set home to POSIX path of (path to home folder)
		set pStatusFile to my env("DTBACKUP_STATUS", home & "Library/Application Support/DTBackup/status.json")
		set pStart to my isoNow()
		set pLastSuccess to ""
		try
			set pLastSuccess to do shell script "plutil -extract letzterErfolg raw -o - " & quoted form of pStatusFile
		end try
		set pValidDays to my validDays(home & "Library/LaunchAgents/com.DTBackup.devonthink.backup.plist")
	end try
	my writeStatus("laeuft", "Sicherung läuft", 0, false)
end startStatus

-- Abstand des Zeitplans in Tagen plus 1
on validDays(plist)
	set script_ to "f=" & quoted form of plist & "; x() { plutil -extract \"$1\" raw -o - \"$f\" 2>/dev/null; }; if x StartCalendarInterval.Weekday >/dev/null; then echo 8; elif x StartCalendarInterval >/dev/null; then echo 2; elif s=$(x StartInterval); then echo $(( (s + 86399) / 86400 + 1 )); else echo 8; fi"
	try
		return (do shell script script_) as integer
	on error
		return 8
	end try
end validDays

on isoNow()
	return do shell script "date +%Y-%m-%dT%H:%M:%S%z | sed 's/\\(..\\)$/:\\1/'"
end isoNow

-- Schreibfehler dürfen das Backup nie abbrechen
on writeStatus(state_, message, errorTotal, countsAsBackup)
	if pStart is "" then return
	try
		set ende to ""
		if state_ is not "laeuft" then set ende to my isoNow()
		if countsAsBackup and (state_ is "ok" or state_ is "warnung") then set pLastSuccess to ende
		set q to quote
		set json to "{" & q & "version" & q & ": 1, " & q & "name" & q & ": " & q & "DEVONthink-Backup" & q & ", " & q & "zustand" & q & ": " & q & state_ & q & ", " & q & "beginn" & q & ": " & q & pStart & q
		if state_ is "laeuft" then
			set json to json & ", " & q & "fortschritt" & q & ": " & my progressText()
			set pLastWrite to current date
		end if
		if (count of pNames) > 0 then set json to json & ", " & q & "datenbanken" & q & ": " & my databasesJSON()
		if ende is not "" then set json to json & ", " & q & "ende" & q & ": " & q & ende & q
		set json to json & ", " & q & "meldung" & q & ": " & q & message & q & ", " & q & "fehler" & q & ": " & errorTotal & ", " & q & "warnungen" & q & ": " & pWarnings
		if pLastSuccess is not "" then set json to json & ", " & q & "letzterErfolg" & q & ": " & q & pLastSuccess & q
		set json to json & ", " & q & "gueltigTage" & q & ": " & pValidDays & "}"
		set f to quoted form of pStatusFile
		set tmp to quoted form of (pStatusFile & ".tmp")
		do shell script "mkdir -p \"$(dirname " & f & ")\" && printf '%s\\n' " & quoted form of json & " > " & tmp & " && mv -f " & tmp & " " & f
	end try
end writeStatus

-- DEVONthink ------------------------------------------------------------

on startDEVONthink()
	try
		tell application id "DNtp" to launch
		repeat 60 times
			try
				tell application id "DNtp" to count of databases
				return true
			end try
			delay 1
		end repeat
	end try
	return false
end startDEVONthink

on listDatabases()
	try
		set rows to {}
		tell application id "DNtp"
			repeat with db in databases
				set end of rows to (name of db) & "@@DTSEP@@" & (path of db)
			end repeat
		end tell
		return my joinLines(rows)
	on error errText
		return "DTBACKUP_LIST_ERROR:" & errText
	end try
end listDatabases

on openIfNeeded(logFile, dbFile)
	try
		tell application id "DNtp"
			repeat with db in databases
				if (path of db) is dbFile then return
			end repeat
			with timeout of 600 seconds
				open database dbFile
			end timeout
		end tell
	on error errText
		my writeLog(logFile, "WARNUNG: Datenbank lässt sich nicht öffnen: " & dbFile & " (" & errText & ")")
	end try
end openIfNeeded

-- Alle zu sichernden geöffneten Datenbanken; der globale Eingang gehört immer dazu.
on collectJobs(wanted)
	set jobs to {}
	set seen to {}
	set skipInbox to (my env("DTBACKUP_SKIP_INBOX", "") is "1")
	tell application id "DNtp"
		set inboxPath to ""
		try
			set inboxPath to path of inbox
		end try
		set allDatabases to databases
		if not skipInbox then
			try
				set allDatabases to allDatabases & {inbox}
			end try
		end if
		repeat with db in allDatabases
			set p to path of db
			set isInbox to (p is inboxPath)
			if (seen does not contain p) and not (isInbox and skipInbox) then
				if (count of wanted) = 0 or wanted contains p or isInbox then
					set end of seen to p
					set end of jobs to {dbName:name of db, dbPath:p, dbUUID:uuid of db, dbEncrypted:encrypted of db}
				end if
			end if
		end repeat
	end tell
	return jobs
end collectJobs

on databaseAvailable(job)
	try
		do shell script "test -d " & quoted form of (dbPath of job)
		my databaseFor(dbUUID of job)
		return true
	on error
		return false
	end try
end databaseAvailable

on requireDatabase(logFile, job)
	if my databaseAvailable(job) then return
	my writeLog(logFile, "KRITISCHER FEHLER: Datenbank nicht mehr erreichbar (Laufwerk getrennt?): " & (dbName of job))
	my fail(logFile, "Datenbank nicht erreichbar: " & (dbName of job), "Datenbank nicht mehr erreichbar (Laufwerk getrennt?)")
end requireDatabase

on databaseFor(theUUID)
	tell application id "DNtp"
		repeat with i from 1 to count of databases
			if (uuid of database i) is theUUID then return database i
		end repeat
		if (uuid of inbox) is theUUID then return inbox
	end tell
	error "Datenbank nicht mehr geöffnet" number 1001
end databaseFor

on verifyDatabase(theUUID)
	set db to my databaseFor(theUUID)
	try
		with timeout of pTimeout seconds
			tell application id "DNtp" to return verify database db
		end timeout
	on error number errNumber
		return errNumber
	end try
end verifyDatabase

on optimizeDatabase(theUUID)
	set db to my databaseFor(theUUID)
	try
		with timeout of pTimeout seconds
			tell application id "DNtp" to return optimize database db
		end timeout
	on error
		return false
	end try
end optimizeDatabase

on compressDatabase(theUUID, zipPath, isEncrypted, passwordText)
	set db to my databaseFor(theUUID)
	try
		do shell script "rm -f " & quoted form of zipPath
		with timeout of pTimeout seconds
			tell application id "DNtp"
				if isEncrypted then
					set ok to compress database db password passwordText to zipPath
				else
					set ok to compress database db to zipPath
				end if
			end tell
		end timeout
		if not ok then return false
		do shell script "test -s " & quoted form of zipPath
		return true
	on error
		return false
	end try
end compressDatabase

on exportDatabase(theUUID, folderPath)
	set db to my databaseFor(theUUID)
	do shell script "rm -rf " & quoted form of folderPath & " && mkdir -p " & quoted form of folderPath
	with timeout of pTimeout seconds
		tell application id "DNtp"
			-- „Tags“ enthält jedes verschlagwortete Dokument noch einmal, der Papierkorb Gelöschtes
			set skipped to {}
			try
				set end of skipped to uuid of (tags group of db)
			end try
			try
				set end of skipped to uuid of (trash group of db)
			end try
			set topRecords to children of (root of db)
			repeat with i from 1 to count of topRecords
				set r to item i of topRecords
				if skipped does not contain (uuid of r) then export record r to folderPath
			end repeat
		end tell
	end timeout
end exportDatabase

-- Dateien ---------------------------------------------------------------

-- Erst vollständig als .part kopieren, Byte für Byte vergleichen, umbenennen, dann das Original löschen
on moveToTarget(logFile, src, targetDir)
	set leaf to do shell script "basename " & quoted form of src
	set dest to targetDir & "/" & leaf
	my writeLog(logFile, "Verschiebe Datei: " & leaf)
	try
		with timeout of pTimeout seconds
			do shell script "ditto --noextattr --noqtn --norsrc --noacl " & quoted form of src & " " & quoted form of (dest & ".part") & " && cmp -s " & quoted form of src & " " & quoted form of (dest & ".part") & " && test -s " & quoted form of (dest & ".part") & " && mv -f " & quoted form of (dest & ".part") & " " & quoted form of dest & " && rm -f " & quoted form of src & " " & quoted form of (src & ".fertig")
		end timeout
		my writeLog(logFile, "Verschoben: " & leaf)
		my writeLog(logFile, "Bestätigt am Ziel: " & leaf)
		return true
	on error errText
		my writeLog(logFile, "KRITISCHER FEHLER: Verschieben fehlgeschlagen: " & leaf & " – Datei bleibt im Temp-Ordner (" & errText & ")")
		return false
	end try
end moveToTarget

-- Kennzeichnet ein Archiv im Temp-Ordner als vollständig geschrieben
on markReady(zipPath)
	do shell script "touch " & quoted form of (zipPath & ".fertig")
end markReady

-- Beim Fortsetzen: liegt die Datei schon am Ziel, oder fertig im Temp-Ordner?
on alreadyDone(logFile, workDir, targetDir, leaf)
	try
		do shell script "test -s " & quoted form of (targetDir & "/" & leaf)
		my writeLog(logFile, "Bereits am Ziel: " & leaf)
		return true
	end try
	try
		do shell script "test -e " & quoted form of (workDir & "/" & leaf & ".fertig") & " && test -s " & quoted form of (workDir & "/" & leaf)
	on error
		return false
	end try
	return my moveToTarget(logFile, workDir & "/" & leaf, targetDir)
end alreadyDone

-- Solange der Lauf nicht fertig ist, gilt der Stand als Teilsicherung
on markPartial(targetDir, today)
	try
		run script pContentsJS in "JavaScript" with parameters {targetDir, today, "0", "0", "false"}
	end try
end markPartial


-- Was DEVONthink außerhalb der Datenbanken speichert. Ohne Lizenzdatei und Protokolle.
on backupSettings(logFile, workDir, targetDir)
	try
		set staging to workDir & "/DEVONthink-Einstellungen"
		set target to targetDir & "/DEVONthink-Einstellungen.zip"
		set script_ to "set -e; s=" & quoted form of staging & "; rm -rf \"$s\"; mkdir -p \"$s/Application Support\" \"$s/Preferences\" \"$s/Application Scripts\"; a=\"$HOME/Library/Application Support/DEVONthink\"; for f in BatchProcessing.plist CustomMetaData.plist Favorites.plist Geotagging.plist OrderedWorkspaces.plist SmartGroups.plist SmartRules.plist Templates.noindex Chat; do if [ -e \"$a/$f\" ]; then ditto \"$a/$f\" \"$s/Application Support/$f\"; fi; done; rm -f \"$s/Application Support/Chat/Tokens.plist\"; p=\"$HOME/Library/Preferences/com.devon-technologies.think.plist\"; if [ -e \"$p\" ]; then cp \"$p\" \"$s/Preferences/\"; fi; c=\"$HOME/Library/Application Scripts/com.devon-technologies.think\"; for f in 'Contextual Menu' Menu Reminders 'Smart Rules' Skills Toolbar; do if [ -e \"$c/$f\" ]; then ditto \"$c/$f\" \"$s/Application Scripts/$f\"; fi; done; find \"$s/Application Scripts\" -name '*.zip' -delete; t=" & quoted form of target & "; ditto -c -k --keepParent \"$s\" \"$t.part\"; mv -f \"$t.part\" \"$t\"; rm -rf \"$s\""
		do shell script script_
		my writeLog(logFile, "Einstellungen gesichert")
	on error errText
		my writeLog(logFile, "WARNUNG: Einstellungen nicht gesichert (" & errText & ")")
	end try
end backupSettings

on findDatabaseFiles(backupRoot, tempRoot)
	set found to paragraphs of (do shell script "mdfind 'kMDItemFSName == \"*.dtBase2\"' 2>/dev/null; true")
	set keep to {}
	repeat with p in found
		set p to p as text
		if p is not "" and p does not contain "/.Trash" and p does not contain "/.MobileBackups" and p does not contain "Backups.backupdb" and p does not start with "/Volumes/.timemachine" and p does not start with (backupRoot & "/") and p does not start with (tempRoot & "/") and p does not end with "/Inbox.dtBase2" then
			set end of keep to p
		end if
	end repeat
	return keep
end findDatabaseFiles

-- Ein Ordner unter /Volumes zählt nur, wenn sein Laufwerk wirklich eingehängt ist.
on volumeAvailable(folderPath)
	if folderPath does not start with "/Volumes/" then return true
	try
		do shell script "v=$(printf '%s' " & quoted form of folderPath & " | cut -d/ -f1-3); test -d \"$v\" && test \"$(stat -f %d \"$v\")\" != \"$(stat -f %d /Volumes)\""
		return true
	on error
		return false
	end try
end volumeAvailable

on rotate(logFile, backupRoot, keepCount)
	set listing to do shell script "cd " & quoted form of backupRoot & " && for d in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]; do [ -d \"$d\" ] && [ ! -e \"$d/.behalten\" ] && echo \"$d\"; done | sort; true"
	if listing is "" then return
	set folders to paragraphs of listing
	set surplus to (count of folders) - keepCount
	repeat with i from 1 to surplus
		set leaf to item i of folders
		try
			do shell script "rm -rf " & quoted form of (backupRoot & "/" & leaf)
			my writeLog(logFile, "Rotation: alten Stand gelöscht: " & leaf)
		on error errText
			my writeLog(logFile, "WARNUNG: Alter Stand nicht löschbar: " & leaf & " (" & errText & ")")
		end try
	end repeat
end rotate

-- Hilfen ----------------------------------------------------------------

on setThrottle(enabled)
	set flag to "-B"
	if enabled then set flag to "-b"
	try
		do shell script "for p in $(pgrep -x DEVONthink); do taskpolicy " & flag & " -p $p; done"
	end try
end setThrottle

on keychainPassword()
	try
		return do shell script "security find-generic-password -s 'DEVONthink Backup' -a backup-password -w 2>/dev/null"
	on error
		return ""
	end try
end keychainPassword

on env(varName, fallback)
	set v to system attribute varName
	if v is "" then return fallback
	-- system attribute liefert Umlaute verfälscht, deshalb den Wert über die Shell lesen
	return do shell script "printf '%s' \"$" & varName & "\"" without altering line endings
end env

on pref(domain, keyName, fallback)
	try
		return do shell script "defaults read " & quoted form of domain & " " & keyName & " 2>/dev/null"
	on error
		return fallback
	end try
end pref

on asNumber(t, fallback)
	try
		return t as integer
	on error
		return fallback
	end try
end asNumber

on writeLog(logFile, msg)
	if msg starts with "WARNUNG" then set pWarnings to pWarnings + 1
	if msg contains "Verschieben fehlgeschlagen" then set pMoveErrors to pMoveErrors + 1
	if msg contains "Archivierung fehlgeschlagen" then set pArchiveErrors to pArchiveErrors + 1
	if msg contains "Verifikation fehlgeschlagen" then set pVerifyErrors to pVerifyErrors + 1
	if msg starts with "KRITISCHER FEHLER: Schlussprüfung" then set pCheckErrors to pCheckErrors + 1
	if msg contains "Export fehlgeschlagen" then set pExportErrors to pExportErrors + 1
	do shell script "printf '%s  %s\\n' \"$(date '+%Y-%m-%d %H:%M:%S')\" " & quoted form of msg & " >> " & quoted form of logFile
end writeLog

on notify(msg)
	try
		display notification msg with title "DTBackup"
	end try
end notify

-- statusText: ohne Pfade und Datenbanknamen
on fail(logFile, reason, statusText)
	set pFailReason to statusText
	if pErrors = 0 then set pErrors to 1
	my writeLog(logFile, "=== Backup fehlgeschlagen ===")
	my notify("Backup fehlgeschlagen: " & reason)
	error reason number 1
end fail

on trimSlash(p)
	repeat while p ends with "/" and (length of p) > 1
		set p to text 1 thru -2 of p
	end repeat
	return p
end trimSlash

on safeName(t)
	return do shell script "printf '%s' " & quoted form of t & " | tr '/:' '--'"
end safeName

on uniqueName(base, used)
	set candidate to base
	set i to 1
	repeat while used contains candidate
		set i to i + 1
		set candidate to base & " " & i
	end repeat
	return candidate
end uniqueName

on joinLines(rows)
	set AppleScript's text item delimiters to linefeed
	set t to rows as text
	set AppleScript's text item delimiters to ""
	return t
end joinLines
