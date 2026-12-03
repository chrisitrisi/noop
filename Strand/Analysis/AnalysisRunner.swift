import Foundation
import JavaScriptCore
import WhoopStore

/// One block of script output, in the order the script produced it.
struct AnalysisOutputBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case text(String)
        case table(columns: [String], rows: [[String]])
        case error(String)
    }
    let id: Int
    let kind: Kind
}

/// The result of one script run.
struct AnalysisRunResult: Equatable {
    var blocks: [AnalysisOutputBlock]
    var durationMs: Int
}

/// Runs a user-written JavaScript analysis over the on-device database.
///
/// Why JavaScript: iOS ships no Python, and embedding an interpreter would add a large native runtime to
/// every build. JavaScriptCore is part of the OS on both Apple platforms, needs no dependency, and runs
/// fully offline, which keeps the Analysis screen inside the project's on-device scope.
///
/// The script sees ONE way into the data: `sql()`, bridged to `WhoopStore.analysisQuery`, which refuses
/// any statement that is not read-only. The helpers in the prelude (`daily()`, `workouts()`, `sleeps()`,
/// `hr()`) are thin JavaScript over that same bridge, reading the same source-id unions the dashboard
/// reads (see `Repository.analysisSources()`). Nothing a script does can write, sync, or leave the device.
enum AnalysisRunner {
    /// Wall-clock budget per run. A runaway loop is stopped rather than left spinning a core.
    static let timeLimitSeconds: Double = 30
    /// Output lines kept per run, so a `log()` inside a 100k-row loop cannot exhaust memory in the UI.
    static let maxBlocks = 2_000

    static func run(script: String, sources: Repository.AnalysisSources) async -> AnalysisRunResult {
        await Task.detached(priority: .userInitiated) {
            runSync(script: script, sources: sources)
        }.value
    }

    private final class Sink {
        var blocks: [AnalysisOutputBlock] = []
        var dropped = 0
        func append(_ kind: AnalysisOutputBlock.Kind) {
            guard blocks.count < AnalysisRunner.maxBlocks else { dropped += 1; return }
            blocks.append(AnalysisOutputBlock(id: blocks.count, kind: kind))
        }
    }

    private static func runSync(script: String, sources: Repository.AnalysisSources) -> AnalysisRunResult {
        let started = Date()
        let sink = Sink()
        guard let context = JSContext() else {
            sink.append(.error("JavaScript engine unavailable."))
            return AnalysisRunResult(blocks: sink.blocks, durationMs: 0)
        }
        applyTimeLimit(to: context)

        context.exceptionHandler = { _, exception in
            let message = exception?.toString() ?? "Unknown error"
            let source = exception?.objectForKeyedSubscript("sourceURL")?.toString() ?? ""
            var line = Int(exception?.objectForKeyedSubscript("line")?.toInt32() ?? 0)
            // Report the line as the wearer sees it in the editor: the user script is wrapped in a
            // one-line function header, and a prelude helper's own line means nothing to them.
            if source.hasSuffix("analysis.js") { line -= Self.wrapperLineOffset } else { line = 0 }
            sink.append(.error(line > 0 ? "\(message) (line \(line))" : message))
        }

        let log: @convention(block) (String) -> Void = { sink.append(.text($0)) }
        context.setObject(log, forKeyedSubscript: "__log" as NSString)

        let table: @convention(block) (String) -> Void = { json in
            guard let data = json.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let columns = obj["columns"] as? [String],
                  let rows = obj["rows"] as? [[String]] else { return }
            sink.append(.table(columns: columns, rows: rows))
        }
        context.setObject(table, forKeyedSubscript: "__table" as NSString)

        let store = sources.store
        let sql: @convention(block) (String, JSValue?) -> JSValue? = { query, params in
            let ctx = JSContext.current()
            let args = (params?.toArray() ?? []).map(Self.analysisValue)
            do {
                let result = try store.analysisQuery(sql: query, arguments: args)
                if result.truncated {
                    sink.append(.text("⚠︎ sql(): result capped at \(WhoopStore.analysisMaxRows) rows. Aggregate in SQL (GROUP BY) for complete answers."))
                }
                let objects = result.rows.map { row -> NSDictionary in
                    let dict = NSMutableDictionary(capacity: row.count)
                    for (i, column) in result.columns.enumerated() {
                        dict[column] = Self.jsObject(row[i])
                    }
                    return dict
                }
                return JSValue(object: objects, in: ctx)
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                ctx?.exception = JSValue(newErrorFromMessage: "sql(): \(message)", in: ctx)
                return JSValue(undefinedIn: ctx)
            }
        }
        context.setObject(sql, forKeyedSubscript: "__sql" as NSString)

        let ids: [String: [String]] = [
            "raw": sources.rawIds,
            "imported": sources.importedIds,
            "computed": sources.computedIds,
            "workouts": sources.workoutIds,
            "sleep": sources.sleepIds,
        ]
        context.setObject(ids, forKeyedSubscript: "__ids" as NSString)

        context.evaluateScript(prelude, withSourceURL: URL(string: "noop-prelude.js"))
        // User code runs inside a function so a top-level `return` ends the script, and `const`/`let`
        // names cannot collide with the prelude's globals.
        context.evaluateScript("(function(){\n\(script)\n})();", withSourceURL: URL(string: "analysis.js"))
        let elapsed = Date().timeIntervalSince(started)
        if elapsed >= timeLimitSeconds - 0.5 {
            sink.append(.error("Stopped after \(Int(timeLimitSeconds)) s. Narrow the date range or aggregate in SQL."))
        }

        if sink.dropped > 0 {
            sink.blocks[sink.blocks.count - 1] = AnalysisOutputBlock(
                id: sink.blocks.count - 1, kind: .text("… \(sink.dropped) more output lines not shown."))
        }
        return AnalysisRunResult(blocks: sink.blocks,
                                 durationMs: Int(Date().timeIntervalSince(started) * 1000))
    }

    /// The user script's own line numbers are offset by the one-line function wrapper above.
    static let wrapperLineOffset = 1

    private static func analysisValue(_ any: Any) -> AnalysisValue {
        switch any {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .int(n.boolValue ? 1 : 0) }
            let d = n.doubleValue
            if d == d.rounded(), abs(d) < 9.0e15 { return .int(Int64(d)) }
            return .double(d)
        case let s as String: return .text(s)
        default: return .null
        }
    }

    private static func jsObject(_ value: AnalysisValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .int(let i): return NSNumber(value: i)
        case .double(let d): return NSNumber(value: d)
        case .text(let s): return s
        }
    }

    /// JavaScriptCore exposes an execution time limit through `JSContextGroupSetExecutionTimeLimit`,
    /// exported by the system framework but declared only in a private header. Resolved at runtime so a
    /// system without the symbol simply runs without the limit instead of failing to link.
    private typealias SetTimeLimitFn = @convention(c) (JSContextGroupRef?, Double, OpaquePointer?, UnsafeMutableRawPointer?) -> Void

    private static func applyTimeLimit(to context: JSContext) {
        // RTLD_DEFAULT (-2 on Apple platforms): search every image already loaded into the process.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                 "JSContextGroupSetExecutionTimeLimit") else { return }
        let fn = unsafeBitCast(symbol, to: SetTimeLimitFn.self)
        fn(JSContextGetGroup(context.jsGlobalContextRef), timeLimitSeconds, nil, nil)
    }

    // MARK: - Prelude

    /// The helper library every script starts with. Kept small and plain on purpose: it is also the
    /// documentation, shown verbatim on the Analysis screen's reference sheet.
    static let prelude = #"""
    const NOOP = { ids: __ids };

    function __fmt(v) {
      if (v === null || v === undefined) return String(v);
      if (typeof v === 'number') return Number.isInteger(v) ? String(v) : String(Math.round(v * 100) / 100);
      if (typeof v === 'object') { try { return JSON.stringify(v); } catch (e) { return String(v); } }
      return String(v);
    }

    /** Print any values, separated by spaces. */
    function log(...values) { __log(values.map(__fmt).join(' ')); }
    globalThis.console = { log: log, info: log, warn: log, error: log };

    /** Print an array of objects as a table. `columns` defaults to the first row's keys. */
    function table(rows, columns) {
      rows = rows || [];
      columns = columns || (rows.length ? Object.keys(rows[0]) : []);
      __table(JSON.stringify({
        columns: columns,
        rows: rows.map(r => columns.map(c => r[c] === null || r[c] === undefined ? '–' : __fmt(r[c])))
      }));
    }

    /** One read-only SQL statement; `?` placeholders bind the extra arguments. Returns an array of row objects. */
    function sql(query, ...params) { return __sql(String(query), params); }

    function __in(list) { return list.map(() => '?').join(','); }

    /** List the database tables, or the columns of one table. */
    function tables() { return sql("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%' ORDER BY name").map(r => r.name); }
    function columns(tableName) { return sql("SELECT name, type FROM pragma_table_info(?)", tableName); }

    /**
     * One row per day (recovery, strain, avgHrv, restingHr, totalSleepMin, …), merged the way the
     * dashboard merges them: imported values first, NOOP-computed values fill the gaps.
     * Optional bounds are 'YYYY-MM-DD' strings.
     */
    function daily(fromDay, toDay) {
      const order = NOOP.ids.imported.concat(NOOP.ids.computed);
      let q = 'SELECT * FROM dailyMetric WHERE deviceId IN (' + __in(order) + ')';
      const p = order.slice();
      if (fromDay) { q += ' AND day >= ?'; p.push(fromDay); }
      if (toDay) { q += ' AND day <= ?'; p.push(toDay); }
      const rows = sql(q, ...p);
      const rank = id => order.indexOf(id);
      rows.sort((a, b) => rank(a.deviceId) - rank(b.deviceId));
      const byDay = {};
      for (const r of rows) {
        const cur = byDay[r.day] || (byDay[r.day] = { day: r.day });
        for (const k in r) {
          if (k === 'deviceId' || k.indexOf('JSON') >= 0) continue;
          if ((cur[k] === null || cur[k] === undefined) && r[k] !== null) cur[k] = r[k];
        }
      }
      return Object.keys(byDay).sort().map(d => byDay[d]);
    }

    /** Workouts from every source the Workouts screen reads, oldest first, near-duplicates collapsed. */
    function workouts(fromTs, toTs) {
      const ids = NOOP.ids.workouts;
      const rows = sql('SELECT deviceId, startTs, endTs, sport, source, durationS, energyKcal, avgHr, maxHr, strain, distanceM, notes FROM workout WHERE deviceId IN (' + __in(ids) + ') AND startTs >= ? AND startTs <= ? ORDER BY startTs',
                       ...ids, fromTs || 0, toTs || 4102444800);
      const out = [];
      for (const w of rows) {
        const dup = out.find(o => Math.abs(o.startTs - w.startTs) < 300 && Math.abs(o.endTs - w.endTs) < 600);
        if (!dup) { w.durationS = w.durationS || (w.endTs - w.startTs); out.push(w); }
      }
      return out;
    }

    /**
     * Sleep sessions, oldest first. `day` is the local wake day, the same key `daily()` uses, so
     * `daily()` row `day` holds the recovery scored for that night.
     */
    function sleeps(fromTs, toTs) {
      const ids = NOOP.ids.sleep;
      const rows = sql('SELECT startTs, endTs, efficiency, restingHr, avgHrv FROM sleepSession WHERE deviceId IN (' + __in(ids) + ') AND endTs >= ? AND startTs <= ? ORDER BY startTs',
                       ...ids, fromTs || 0, toTs || 4102444800);
      const out = [];
      for (const s of rows) {
        const dup = out.find(o => Math.min(o.endTs, s.endTs) - Math.max(o.startTs, s.startTs) > 0.5 * (s.endTs - s.startTs));
        if (!dup) { s.durationMin = Math.round((s.endTs - s.startTs) / 60); s.day = day(s.endTs); out.push(s); }
      }
      return out;
    }

    /** Heart-rate samples { ts, bpm } between two unix timestamps (seconds). Prefer SQL aggregates for long ranges. */
    function hr(fromTs, toTs) {
      const ids = NOOP.ids.raw;
      return sql('SELECT ts, bpm FROM hrSample WHERE deviceId IN (' + __in(ids) + ') AND ts >= ? AND ts <= ? ORDER BY ts', ...ids, fromTs, toTs);
    }

    function __pad(n) { return (n < 10 ? '0' : '') + n; }
    /** Local calendar day 'YYYY-MM-DD' of a unix timestamp (seconds). */
    function day(ts) { const d = new Date(ts * 1000); return d.getFullYear() + '-' + __pad(d.getMonth() + 1) + '-' + __pad(d.getDate()); }
    /** Local clock time 'HH:MM' of a unix timestamp (seconds). */
    function time(ts) { const d = new Date(ts * 1000); return __pad(d.getHours()) + ':' + __pad(d.getMinutes()); }
    /** Unix timestamp (seconds) of local midnight starting 'YYYY-MM-DD'. */
    function ts(dayString) { const p = dayString.split('-').map(Number); return Math.floor(new Date(p[0], p[1] - 1, p[2]).getTime() / 1000); }
    /** Day string `n` days before / after `dayString`. */
    function addDays(dayString, n) { return day(ts(dayString) + n * 86400 + 7200); }

    function __nums(a) { return a.filter(x => typeof x === 'number' && !isNaN(x)); }
    function sum(a) { return __nums(a).reduce((s, x) => s + x, 0); }
    function mean(a) { const n = __nums(a); return n.length ? sum(n) / n.length : null; }
    function median(a) { const n = __nums(a).sort((x, y) => x - y); if (!n.length) return null; const m = Math.floor(n.length / 2); return n.length % 2 ? n[m] : (n[m - 1] + n[m]) / 2; }
    function stdev(a) { const n = __nums(a); if (n.length < 2) return null; const m = mean(n); return Math.sqrt(sum(n.map(x => (x - m) * (x - m))) / (n.length - 1)); }
    function round(x, digits) { if (x === null || x === undefined) return x; const f = Math.pow(10, digits || 0); return Math.round(x * f) / f; }
    """#
}
