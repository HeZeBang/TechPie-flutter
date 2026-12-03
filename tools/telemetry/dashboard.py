"""Render the private TechPie dashboard from a consistent, read-only SQLite snapshot."""
import argparse
from contextlib import closing
from datetime import datetime, timedelta, timezone
from html import escape
from pathlib import Path
import sqlite3
from string import Template

from reports import DAY, make_report, utc

LABELS = {
    'home': '首页', 'schedule': '课表', 'deadlines': '待办 DDL', 'settings': '设置',
    'profile': '我的', 'campus_services': '校园服务', 'feedback': '意见反馈',
    'elrc_recordings': '课程录播', 'ecourse': '课程平台', 'student_leave': '请假',
    'campus_card': '校园卡', 'oa_gym': '体育场馆', 'egate_xshd': '学生活动',
    'egate_activity_venues': '活动场馆',
    'study_plan': '培养方案', 'blackboard': 'Blackboard', 'student_allowance': '补助',
    'grades': '成绩', 'course_catalog': '课程目录', 'pnp_minor': 'P/NP 与辅修',
    'academic_certificates': '学业证明', 'holiday_travel': '节假日离返校',
    'campus_jobs': '校园岗位', 'counseling': '心理咨询', 'library_reservation': '图书馆预约',
    'more': '更多',
}


def percent(value):
    return '—' if value is None else f'{value:g}%'


def millis(value):
    return '—' if value is None else f'{value:,.0f} ms'


def table(headers, rows, empty):
    rows = list(rows)
    if not rows:
        return f'<p class="empty">{escape(empty)}</p>'
    head = ''.join(f'<th scope="col">{escape(h)}</th>' for h in headers)
    body = ''.join('<tr>' + ''.join(f'<td>{escape(str(v))}</td>' for v in row) + '</tr>' for row in rows)
    return f'<div class="scroll" tabindex="0"><table><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table></div>'


def render(db, now):
    now = now.astimezone(timezone.utc)
    cutoff = int(now.timestamp() * 1000)
    today = now.date()
    dates = [today - timedelta(days=i) for i in reversed(range(14))]
    db.execute('BEGIN')
    try:
        report = make_report(db, cutoff)
        midnight = cutoff - cutoff % DAY
        active = dict(db.execute("""
            SELECT date(at / 1000,'unixepoch'), count(DISTINCT installation) FROM event
            WHERE kind IN ('app_open','first_launch') AND at BETWEEN ? AND ? GROUP BY 1
        """, (midnight - 13 * DAY, cutoff)))
        recent_events = db.execute(
            """
            SELECT platform, version, count(DISTINCT installation), count(*), max(at)
            FROM event
            WHERE at > ? AND at <= ?
            GROUP BY platform, version
            ORDER BY max(at) DESC, platform, version
            """,
            (cutoff - DAY, cutoff),
        ).fetchall()
    finally:
        db.rollback()
    a, f, r = report['adoption'], report['feedback'], report['recordings']['all']
    cards = [
        ('30 天活跃安装', f"{a['active_installations_30d']:,}", '过去 30 天打开过应用的安装数'),
        ('参与首次启动', f"{a['participating_first_launches']:,}", '累计记录的首次启动安装数'),
        ('反馈已送达', f"{f['forms_delivered']:,}", f"累计打开 {f['forms_opened']:,} 份反馈表单"),
        ('录播早期错误率', percent(r['error_within_10s_percent']), '打开录播后 10 秒内发生错误的访问占比'),
    ]
    metrics = ''.join(f'<article><h2>{title}</h2><strong>{value}</strong><small>{note}</small></article>'
                      for title, value, note in cards)
    peak = max(active.values(), default=0)
    bars = []
    for day in dates:
        count = active.get(day.isoformat(), 0)
        height = round(100 * count / max(peak, 1))
        bars.append(f'<div class="day" title="{day} · {count}"><b>{count}</b>'
                    f'<div class="track"><i style="height:{height}%"></i></div><small>{day:%m/%d}</small></div>')
    days = [d.isoformat() for d in dates[-7:]]
    features = {}
    for row in report['daily_features']:
        if row['day'] in days:
            features.setdefault(row['feature'], {})[row['day']] = row['installations']
    ordering = sorted(features, key=lambda key: (-sum(features[key].values()), key))
    return Template(Path(__file__).with_name('dashboard.html').read_text()).substitute(
        stamp=now.strftime('%Y-%m-%d %H:%M UTC'), cards=metrics, chart=''.join(bars),
        period=f'{dates[0]:%m/%d} – {today:%m/%d}',
        recent_events=table(
            ['平台', '版本', '安装数', '事件数', '最新事件时间（UTC）'],
            ((platform, version, installations, events, utc(at).strftime('%m-%d %H:%M:%S'))
             for platform, version, installations, events, at in recent_events),
            '近 24 小时暂无事件。',
        ),
        features=table(['功能'] + [day[5:].replace('-', '/') for day in days],
                       ((LABELS.get(key, key), *(features[key].get(day, 0) for day in days)) for key in ordering),
                       '近 7 天暂无功能打开记录。'),
        feedback=table(['反馈状态', '数量'], [
            ('打开表单', f['forms_opened']), ('最终送达', f['forms_delivered']),
            ('提交失败响应次数', f['failed_submission_responses']), ('未满 24 小时', f['under_24h']),
            ('24 小时内送达（已满观察期）', f['delivered_within_24h']),
            ('24 小时内未尝试提交', f['undelivered_at_24h_no_attempt']),
            ('24 小时未送达 · 失败或待确认', f['undelivered_at_24h_failed_or_unconfirmed']),
        ], ''),
        recordings=table(['录播指标', '数值'], [
            ('访问次数', r['visits']), ('10 秒内出错的访问', r['error_within_10s']),
            ('发生早期错误的安装数', r['installations_with_early_error']),
            ('30 秒内退出占比', percent(r['exit_within_30s_percent'])),
            ('成功加载课程列表', r['usable_lists']), ('加载耗时中位数', millis(r['median_load_ms'])),
            ('加载耗时 P95', millis(r['p95_load_ms'])),
        ], ''),
        versions=table(['版本', '平台', '访问', '错误率', '加载 P95'],
                       ((v['version'], v['platform'], v['visits'], percent(v['visits_with_error_percent']),
                         millis(v['p95_load_ms'])) for v in report['recordings']['by_version_platform']), '暂无录播访问记录。'),
        cohorts=table(['首次启动周', '观察期', '首次启动', '7 天内登录', '转化率'],
                     ((v['week_start'], '已结束' if v['status']=='complete' else '观察中', v['first_launches'],
                       v['first_login_within_7d'], percent(v['first_login_percent']))
                      for v in reversed(a['first_login_cohorts'])), '暂无参与计划的首次启动记录。'),
        stores=table(['日期', '渠道', '平台', '安装数'],
                     ((v['day'], v['distributor'], v['platform'], v['installs'])
                      for v in reversed(a['store_installs'])), '尚未导入商店安装数据。'))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('database', type=Path)
    args = parser.parse_args()
    with closing(sqlite3.connect(args.database.resolve().as_uri() + '?mode=ro', uri=True)) as db:
        db.row_factory = sqlite3.Row
        print(render(db, datetime.now(timezone.utc)))
