#include "core/History.h"

#include <QSet>
#include <QTimeZone>

#include <algorithm>

namespace lucerne {
namespace HistoryPruner {

namespace {

const QString stampFormat = QStringLiteral("yyyyMMdd'T'HHmmss'Z'");

QString bucketKey(const QDateTime &timestamp, qint64 ageSeconds) {
    const qint64 t = timestamp.toSecsSinceEpoch();
    constexpr qint64 day = 86'400;
    if (ageSeconds < day) return QStringLiteral("h%1").arg(t / 3600);          // hourly, last day
    if (ageSeconds < 30 * day) return QStringLiteral("d%1").arg(t / day);      // daily, last month
    if (ageSeconds < 365 * day) return QStringLiteral("w%1").arg(t / (7 * day)); // weekly, last year
    return QStringLiteral("M%1").arg(t / (30 * day));                          // ~monthly beyond
}

/// The subset of timestamps to retain (newest-first tiers).
QSet<QDateTime> keep(QVector<QDateTime> timestamps, const QDateTime &now,
                     int recent = 12, int maxCount = 120) {
    std::sort(timestamps.begin(), timestamps.end(),
              [](const QDateTime &a, const QDateTime &b) { return a > b; });  // newest first
    QVector<QDateTime> kept;
    QSet<QString> seenBuckets;
    for (int index = 0; index < timestamps.size(); ++index) {
        const QDateTime &timestamp = timestamps[index];
        if (index < recent) {
            kept.append(timestamp);
            continue;
        }
        const QString bucket = bucketKey(timestamp, timestamp.secsTo(now));
        if (!seenBuckets.contains(bucket)) {
            seenBuckets.insert(bucket);
            kept.append(timestamp);
        }
    }
    if (kept.size() > maxCount) kept.resize(maxCount);
    return QSet<QDateTime>(kept.begin(), kept.end());
}

} // namespace

QVector<HistorySnapshot> updated(const QVector<HistorySnapshot> &history,
                                 const QString &markdown, const QDateTime &now) {
    QVector<HistorySnapshot> snapshots = history;
    const auto newest = std::max_element(snapshots.begin(), snapshots.end(),
        [](const HistorySnapshot &a, const HistorySnapshot &b) {
            return a.timestamp < b.timestamp;
        });
    if (newest == snapshots.end() || newest->markdown != markdown) {
        // A clock correction must not put this save behind an older edit.
        // Archive names have second precision, so advance past any collision.
        QSet<QString> takenNames;
        for (const HistorySnapshot &s : snapshots) takenNames.insert(entryName(s.timestamp));
        QDateTime stamp = now.toUTC();
        if (newest != snapshots.end() && newest->timestamp > stamp)
            stamp = newest->timestamp.toUTC();
        while (takenNames.contains(entryName(stamp))) stamp = stamp.addSecs(1);
        snapshots.append({stamp, markdown});
    }
    const QSet<QDateTime> keepDates = keep([&] {
        QVector<QDateTime> stamps;
        for (const HistorySnapshot &s : snapshots) stamps.append(s.timestamp);
        return stamps;
    }(), now);
    QVector<HistorySnapshot> result;
    for (const HistorySnapshot &s : snapshots)
        if (keepDates.contains(s.timestamp)) result.append(s);
    std::sort(result.begin(), result.end(),
              [](const HistorySnapshot &a, const HistorySnapshot &b) {
                  return a.timestamp < b.timestamp;
              });
    return result;
}

QString entryName(const QDateTime &timestamp) {
    return directory() + timestamp.toUTC().toString(stampFormat) + QStringLiteral(".md");
}

QDateTime timestampFromEntryName(const QString &name) {
    if (!name.startsWith(directory()) || !name.endsWith(QLatin1String(".md")))
        return {};
    const QString stem = name.mid(directory().size(),
                                  name.size() - directory().size() - 3);
    // Parse the two halves separately and combine as UTC directly. Parsing the
    // whole stamp with QDateTime::fromString would go through LOCAL time first
    // (the 'Z' is a literal), and a UTC wall-clock string that lands in the
    // host zone's DST spring-forward gap comes back invalid — which would
    // silently drop that recovery snapshot on the next save.
    if (stem.size() != 16 || stem[8] != QLatin1Char('T') || !stem.endsWith(QLatin1Char('Z')))
        return {};
    const QDate date = QDate::fromString(stem.left(8), QStringLiteral("yyyyMMdd"));
    const QTime time = QTime::fromString(stem.mid(9, 6), QStringLiteral("HHmmss"));
    if (!date.isValid() || !time.isValid()) return {};
    return QDateTime(date, time, QTimeZone::utc());
}

} // namespace HistoryPruner
} // namespace lucerne
