# Saved Operations list, format version 1

Lungfish Genome Explorer (LGE) keeps the Operations list of each project inside the project. The list comes back after the project closes and opens again, after a relaunch and in a copy of the project folder, and each row stays until a person clears it. Each saved row has a record and may have a separate log. The types are `PersistedOperationRecord` (`Sources/LungfishKit/PersistedOperationRecord.swift`) and `PersistedOperationLog` (`Sources/LungfishKit/PersistedOperationLog.swift`), and the store that reads and writes them follows this page.

## Where the files are

The files sit in `<root>/.lungfish/operations/`, beside the project lock in the root's own `.lungfish/` folder (`Sources/LungfishCore/Storage/ProjectLock.swift:108-112`).

| File | What it holds | When it is read |
| --- | --- | --- |
| `<recordID>.json` | The row itself, about 1 KB | At every open, each file up to 64 KB |
| `<recordID>.log.json` | The row's log lines and the content of its failure report | Only when a person opens the row's log |

`<recordID>` is the row's UUID as `UUID.uuidString` spells it, in capitals. A store builds every file name from a UUID and never from text in a file, and it skips a file whose name is not a UUID. `PersistedOperationRecord.fileName(for:)` and `logFileName(for:)` give the two names.

## The record

| Key | Type | Required | What it holds |
| --- | --- | --- | --- |
| `formatVersion` | integer | yes | 1 |
| `recordID` | UUID string | yes | The row's id on disk, the same as its file name |
| `title` | string | yes | The row's title |
| `operationType` | string | yes | The raw value of `OperationType`, such as `Classification`. An unknown value loads as `Workflow` |
| `state` | string | yes | `running`, `cancelling`, `completed`, `cancelled`, `failed`, `interrupted` or `waiting`, the state when the record was written |
| `startedAt` | time | yes | When the row began |
| `finishedAt` | time | no | When the row ended, or the time of the quit or close flush |
| `wallTimeSeconds` | number | no | Seconds from start to end |
| `peakMemoryBytes` | integer | no | The peak memory of the row's process |
| `warningCount` | integer | yes | Warnings the row logged, so Completed with Warnings comes back before its log loads |
| `lastDetail` | string | yes | The row's last detail line |
| `errorMessage`, `errorDetail` | string | no | Why the row failed |
| `cliCommand` | string | no | The command as display text |
| `outputs`, `bundles` | array of paths | yes | What the row made |
| `targetBundle` | path | no | The bundle the row locked |
| `failureReportFileName` | string | no | The file name of the failure report, never its path |
| `hasSavedLog` | boolean | yes | True once the log file was written |
| `trackedAnalysisFolder` | `@/` path | no | The analysis folder the row's run wrote, used only to match a run found on disk |
| `stopMark` | string | no | `quit` or `projectClose`, set by the flush of a quit or a project close, or by a quit's cancel |

A time is a UTC ISO 8601 string with milliseconds, such as `2026-12-06T14:03:07.125Z`. The keys are sorted, slashes are not escaped, and a key with no value is left out.

A path is `@/<path>` inside the project or `<external>/<name>` outside it, as `PortablePath.sanitize(path:context:)` writes it with `PortablePath.Context(projectURL:)` for the project's root. A writer never uses `Context.forFile(at:)`, which finds a project only by its `.lungfish` extension and so misses a Finder copy named `P.lungfish copy`.

The record holds no workflow run id, no route context (an absolute project URL and a window id), no cancel callback and no progress.

## The log

| Key | Type | Required | What it holds |
| --- | --- | --- | --- |
| `formatVersion` | integer | yes | 1 |
| `recordID` | UUID string | yes | The record's id |
| `entries` | array | yes | The log lines, oldest first |
| `totalEntryCount` | integer | yes | Every line the row logged, with those the marker stands for |
| `errorMessage`, `errorDetail` | string | no | The content of the failure report, longer than the record keeps |

Each entry holds `timestamp` (a time), `level` (`debug`, `info`, `warning` or `error`) and `message`. The one line that stands for omitted lines also holds `"isElisionMarker": true`, and its message reads `… N entries omitted`, as a live row's marker does.

## Which write happens when

| Event | What is written | After a crash in the middle |
| --- | --- | --- |
| Begin | The record, with state `running` | A running row |
| A log line or a progress update | Nothing | Nothing to recover |
| A job ends while the recorder is attached to the project | The log first, then the record with `hasSavedLog` true if the log was saved. The record is the commit point | The old record. A reader treats the log as absent until the record says `hasSavedLog` |
| The quit or close flush | The record of each row still running or cancelling, with the flush time as `finishedAt` and the flush's `stopMark` | The row reads as a crash |
| Clear | A delete of the record, then of the log | A log with no record |
| An open that may write | A delete of each log that has no record. `DurableReplace` recovery removes the stages a stopped write left (`Sources/LungfishCore/Storage/DurableReplace.swift:76-80`) | Nothing to recover |

When a job ends while the [recorder](../../Sources/LungfishKit/OperationCenter+SavedHistory.swift) is detached from the project, it queues no update or log. If a worker acknowledges cancellation during that time, the saved `cancelling` record keeps its `projectClose` mark and loads as Interrupted. If the recorder reattaches first, the live row stays Cancelling until acknowledgement. The recorder can then save `cancelled` without a close mark.

Every publication goes through `DurableReplace` and every rename through `PortableRename`, as `docs/contracts/EXTERNAL-VOLUMES.md` sets. A write stages `.<name>.lungfish-stage-<UUID>` beside its target, and on exFAT it rotates through a `.lungfish-swap-` tombstone.

## Caps

Text caps count encoded bytes, the bytes a text takes inside the JSON string with its escapes. A cut text ends with `… (cut)`.

| Cap | Value | Past the cap |
| --- | --- | --- |
| A record file | 65,536 bytes | Not read. A record that would pass it is not written, and the store logs one line |
| `title` | 1,024 encoded bytes | Cut |
| `lastDetail` | 2,048 encoded bytes | Cut |
| `errorMessage` in the record | 4,096 encoded bytes | Cut |
| `errorDetail` in the record | 8,192 encoded bytes | Cut |
| `cliCommand` | 16,384 encoded bytes | Cut |
| All paths of one record | 24,576 encoded bytes | A path is never cut. A path that does not fit is left out |
| Log lines | 2,000, the cap of a live row (`OperationCenter.swift:279-290`) | The first lines and the last are kept, with one marker line between them |
| One log message | 4,096 encoded bytes | Cut |
| `errorMessage` in the log | 4,096 encoded bytes | Cut |
| `errorDetail` in the log | 65,536 encoded bytes | Cut |
| A log file | 2,097,152 bytes | Lines from the middle are dropped until the file fits, and the marker counts them. A larger file is not read |

## The sanitizer

Every text field passes through one sanitizer before it is written. These are the title, the last detail, the error message and detail, the CLI command, each log line and the report's error message and detail. The app passes `PortablePath.sanitize(shareableText:context:)`, which removes secrets, writes paths in their `@/` and `<external>/<name>` forms, and removes volume names, temporary paths, the account name and host names. Each removal leaves a visible placeholder.

Path fields pass through `PortablePath.sanitize(path:context:)` and not through the sanitizer, so they resolve again. The failure report stays in `~/Library/Logs/<app>/Operations/Failures`, and the record keeps only its file name. A report name that the sanitizer would change, or a name that holds `/` or `..`, is not kept.

## Loading a row

A load reads each record and makes a row in memory. It changes no file.

| Saved as | `stopMark` | Loads as | Detail |
| --- | --- | --- | --- |
| `running` | none | Interrupted | Stopped when Lungfish quit unexpectedly |
| `running` | `quit` | Interrupted | Stopped when Lungfish quit |
| `cancelling` | none or `quit` | Interrupted | Stopped when Lungfish quit |
| `cancelled` | `quit` | Interrupted | Stopped when Lungfish quit |
| `running`, `cancelling` or `cancelled` | `projectClose` | Interrupted | Stopped when the project closed |
| `cancelled` | none | Cancelled | The saved last detail |
| `completed`, `failed` or `interrupted` | any | The same state | The saved last detail |
| `waiting` | none or `quit` | Interrupted | Stopped when Lungfish quit |

The restore skips a waiting BLAST row, since the BLAST monitor makes it again. The Interrupted state exists in memory only. A row with no `finishedAt` loads with no finish time, and the panel shows "Time not recorded".

A restored row gets a fresh live id, and the session that opens the project gives it its route context. Only `@/` paths that stay under the root after standardizing come back, and an `<external>` path never resolves. No loaded path ever becomes the folder that Remove Partial Output deletes. That folder comes only from a run found on disk whose folder matches `trackedAnalysisFolder`. The report resolves by its file name in Lungfish's Logs folder.

## Read-only opens

A project opens read-only when another process holds its lock or a project file is not writable (`Sources/LungfishApp/StateManagement/ProjectSession.swift:45-62`). A read-only open reads the records and writes nothing, not even the folder. The panel says the list is not saved.

## What a store refuses

A read-only session can load saved records. The store checks permission to write when it processes a pending change.

| Check | What the store does |
| --- | --- |
| The project is writable, its volume is present and this process holds the writer lease | If this check fails, the [store](../../Sources/LungfishKit/OperationHistoryStore+Files.swift) skips the write, logs the refusal and tells the panel that the list is not saved |
| `.lungfish` and `operations/` are real folders | The store checks each with `lstat` and neither reads from nor writes into a symbolic link |
| The project root exists | The store never calls `createDirectory` on the root or above it, and makes `.lungfish/operations/` only under a root whose lease it holds |
| A file holds the `formatVersion` this build reads | A file of a newer version is never overwritten or deleted. A log is an orphan only when no `<recordID>.json` file exists, whatever that file's version, so a log beside a record this build cannot read stays |
| A record is within its 64 KB cap | A record over it is skipped with one log line, and the rest of the list loads |

## Versions

This page describes version 1. A file of another version, or a file with no whole-number `formatVersion`, reads as empty, and a writer never overwrites or deletes it. `PersistedOperationRecord.formatVersion(in:)` reads the version alone. Readers ignore unknown keys, so version 1 can add an optional key later. A new required key, or a new value of `state`, `stopMark` or a log level, needs version 2. The frozen version 1 files are in `Tests/LungfishKitTests/PersistedOperationRecordTests.swift`.

## What a Finder copy carries

Finder copies hidden folders, so a copy such as `P.lungfish copy` carries `.lungfish/operations/` and its list. Its `@/` paths resolve against the copy's own root. The files hold no home path, account name or host name, since every text passed the sanitizer. The failure reports stay on the Mac that wrote them, so on another Mac a failed row's report is no longer in Lungfish's Logs folder.

## What the list is not

The list is app state, not a provenance record (`docs/contracts/RECORDING-PROVENANCE.md`), so it adds no sidecar name that record readers must learn. Four conditions keep it so.

1. Nothing in provenance reads it or takes a path from it, not `provenance verify`, not the Inspector and not storage cleanup.
2. It is never written inside a result folder or a bundle, only in the root's `.lungfish/` folder.
3. Its CLI command is cleaned display text and never an argv. Run Again keeps reading the run's `.lungfishrun` (`Sources/LungfishApp/Views/WorkflowOperations/WorkflowOperationsWindowController.swift:297-301`). Copy CLI Command turns `@/` paths into this Mac's paths and keeps every other placeholder.
4. A load rewrites no file.

The list is also not the `.lungfish-operation-history` folder that `ProjectOperationHistoryWriter` keeps at the project root (`Sources/LungfishWorkflow/Storage/ProjectOperationHistoryWriter.swift:36-38`). That folder is an append-only record per operation for the project storage code, which never reads the list, and the list never reads that folder. Its tests are `ProjectOperationHistoryWriterTests`, and the list's are `PersistedOperationRecordTests`.

## The sidebar watcher

`FileSystemWatcher.classify` ignores every path whose first part under the watched root is `.lungfish` or `._.lungfish` before it counts a burst, so a write or a Clear in the list never reloads the sidebar, even past the burst threshold of 500 paths on an exFAT disk. One prefix covers each file, its stage, its tombstone, its `._` twin and `project.lock.replace`. A `.lungfish` folder deeper in the tree still counts.
