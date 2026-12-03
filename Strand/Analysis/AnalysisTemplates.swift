import SwiftUI

/// A starter script on the Analysis screen. Templates are read-only examples; the wearer copies one into
/// their own script list and edits it there.
struct AnalysisTemplate: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let code: String
}

enum AnalysisTemplates {
    static let all: [AnalysisTemplate] = [eveningCardio, recoveryOverview, hourlyHeartRate, schema]

    /// The question that motivated the Analysis screen: how much does an evening cardio session shortly
    /// before bed cost the next morning's recovery? Compares each such night against the wearer's own
    /// surrounding nights, not against a population figure.
    static let eveningCardio = AnalysisTemplate(
        id: "evening_cardio",
        title: "Evening cardio vs. recovery",
        code: #"""
// Evening cardio shortly before bed -> recovery the next morning.
// Change these settings to fit your question:
const MIN_MIN = 25;        // shortest workout (minutes)
const MAX_MIN = 75;        // longest workout (minutes)
const MAX_GAP_H = 3;       // workout end -> falling asleep, at most (hours)
const NOT_CARDIO = /strength|weight|lift|yoga|pilates|stretch|meditat|kraft/i;

const byDay = {};
for (const d of daily()) byDay[d.day] = d;

const nights = sleeps().filter(s => s.durationMin >= 180);   // main sleep only, no naps
const allWorkouts = workouts();

const rows = [];
const quiet = [];   // nights with no workout in the hours before bed
for (const s of nights) {
  const d = byDay[s.day];
  if (!d || d.recovery == null) continue;
  const before = allWorkouts.filter(w => w.endTs <= s.startTs && s.startTs - w.endTs <= MAX_GAP_H * 3600);
  const cardio = before.find(w => !NOT_CARDIO.test(w.sport)
                               && w.durationS >= MIN_MIN * 60 && w.durationS <= MAX_MIN * 60);
  if (cardio) {
    rows.push({ s, d, w: cardio });
  } else if (before.length === 0) {
    quiet.push({ s, d });
  }
}

if (rows.length === 0) {
  log('No matching nights yet. Try a larger MAX_GAP_H, or check workouts() for your sport names.');
  return;
}

// Personal baseline: mean recovery of the quiet nights in the 14 days before each cardio night.
const quietByDay = {};
for (const q of quiet) quietByDay[q.s.day] = q.d;
function baseline(dayStr, key) {
  const vals = [];
  for (let i = 1; i <= 14; i++) {
    const q = quietByDay[addDays(dayStr, -i)];
    if (q && q[key] != null) vals.push(q[key]);
  }
  return vals.length >= 3 ? mean(vals) : null;
}

const detail = rows.map(({ s, d, w }) => {
  const base = baseline(s.day, 'recovery');
  return {
    night: s.day,
    sport: w.sport,
    min: round(w.durationS / 60),
    avgHr: w.avgHr,
    ended: time(w.endTs),
    asleep: time(s.startTs),
    gapH: round((s.startTs - w.endTs) / 3600, 1),
    recovery: round(d.recovery),
    vs14d: base == null ? null : round(d.recovery - base, 1),
    hrv: round(d.avgHrv),
    rhr: d.restingHr,
  };
});

const cardioRec = rows.map(r => r.d.recovery);
const quietRec = quiet.map(q => q.d.recovery);
const diffs = detail.map(r => r.vs14d).filter(x => x != null);

log('Evening cardio nights:', rows.length, '· quiet nights:', quiet.length);
table([
  { group: 'Cardio ≤ ' + MAX_GAP_H + ' h before bed', nights: rows.length,
    recovery: round(mean(cardioRec), 1), hrv: round(mean(rows.map(r => r.d.avgHrv)), 1), rhr: round(mean(rows.map(r => r.d.restingHr)), 1) },
  { group: 'No workout before bed', nights: quiet.length,
    recovery: round(mean(quietRec), 1), hrv: round(mean(quiet.map(q => q.d.avgHrv)), 1), rhr: round(mean(quiet.map(q => q.d.restingHr)), 1) },
]);
log('Difference in mean recovery:', round(mean(cardioRec) - mean(quietRec), 1), 'points');
if (diffs.length) {
  log('Against your own previous 14 days:', round(mean(diffs), 1), 'points on average (', diffs.length, 'nights with enough baseline)');
}
log('');
table(detail);
if (rows.length < 8) log('Only', rows.length, 'nights: treat this as a hint, not a result.');
"""#)

    static let recoveryOverview = AnalysisTemplate(
        id: "recovery_overview",
        title: "Recovery, last 30 days",
        code: #"""
// Recovery, HRV, resting HR and sleep for the last 30 days.
const today = day(Date.now() / 1000);
const rows = daily(addDays(today, -30), today);
table(rows.map(d => ({
  day: d.day,
  recovery: round(d.recovery),
  strain: round(d.strain, 1),
  hrv: round(d.avgHrv),
  rhr: d.restingHr,
  sleepH: d.totalSleepMin == null ? null : round(d.totalSleepMin / 60, 1),
})));
log('Mean recovery:', round(mean(rows.map(d => d.recovery)), 1),
    '· median:', round(median(rows.map(d => d.recovery)), 1));
"""#)

    static let hourlyHeartRate = AnalysisTemplate(
        id: "hourly_hr",
        title: "Heart rate by hour of day (SQL)",
        code: #"""
// Average heart rate per hour of the day over the last 14 days, aggregated in SQL
// (fast even over millions of samples).
const since = Math.floor(Date.now() / 1000) - 14 * 86400;
const ids = NOOP.ids.raw;
const rows = sql(
  "SELECT CAST(strftime('%H', ts, 'unixepoch', 'localtime') AS INTEGER) AS hour, " +
  "ROUND(AVG(bpm), 1) AS avgBpm, MIN(bpm) AS minBpm, MAX(bpm) AS maxBpm, COUNT(*) AS samples " +
  "FROM hrSample WHERE ts >= ? AND deviceId IN (" + ids.map(() => '?').join(',') + ") " +
  "GROUP BY hour ORDER BY hour",
  since, ...ids);
table(rows);
"""#)

    static let schema = AnalysisTemplate(
        id: "schema",
        title: "What data is there?",
        code: #"""
// Every table, its columns, and how many rows it holds.
for (const t of tables()) {
  const n = sql('SELECT COUNT(*) AS n FROM "' + t + '"')[0].n;
  log(t + ' (' + n + ' rows): ' + columns(t).map(c => c.name).join(', '));
}
"""#)
}
