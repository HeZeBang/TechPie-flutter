"""Render the internal announcement console and validate its publication form."""
from datetime import datetime, timedelta, timezone
from html import escape
import re
from string import Template
from urllib.parse import urlsplit


BASE = "/dashboard/announcements"
MAX_BUTTONS = 8
MAX_TITLE = 120
MAX_MARKDOWN = 12000
CST = timezone(timedelta(hours=8))


def parse_create(fields):
    """Parse application/x-www-form-urlencoded fields with blank values kept."""
    allowed = {"nonce", "title", "markdown", "readingType", "minReadSeconds",
               "buttonLabel", "buttonUrl"}
    if set(fields) - allowed:
        raise ValueError("发布表单包含未知字段。")

    def single(key, label, default=None):
        values = fields.get(key)
        if values is None and default is not None:
            return default
        if not values or len(values) != 1:
            raise ValueError(f"请检查{label}。")
        return values[0]

    nonce = single("nonce", "发布标识")
    if not re.fullmatch(r"[a-f0-9]{32}", nonce):
        raise ValueError("发布标识无效，请重新打开公告管理页。")

    title = single("title", "公告标题").strip()
    # Preserve indentation in Markdown lists and code blocks.
    markdown = single("markdown", "公告正文").replace("\r\n", "\n").replace("\r", "\n")
    if not title or len(title) > MAX_TITLE or not title.isprintable():
        raise ValueError(f"请输入 1–{MAX_TITLE} 字的单行标题。")
    if not markdown.strip() or len(markdown) > MAX_MARKDOWN or "\0" in markdown:
        raise ValueError(f"请输入 1–{MAX_MARKDOWN} 字的 Markdown 正文。")

    reading_type = single("readingType", "阅读类型")
    if reading_type not in ("normal", "required"):
        raise ValueError("请选择普通阅读或强制阅读。")
    raw_seconds = single("minReadSeconds", "阅读时长", "")
    seconds = 0
    if reading_type == "required":
        if not re.fullmatch(r"[0-9]{1,4}", raw_seconds) or not 1 <= int(raw_seconds) <= 3600:
            raise ValueError("强制阅读时长须为 1–3600 秒的整数。")
        seconds = int(raw_seconds)

    labels = fields.get("buttonLabel", [])
    urls = fields.get("buttonUrl", [])
    if len(labels) != len(urls) or len(labels) > MAX_BUTTONS:
        raise ValueError("每个按钮须有名称和网址，最多可添加 8 个。")
    buttons = []
    for i, (label, url) in enumerate(zip(labels, urls), 1):
        label, url = label.strip(), url.strip()
        if not label and not url:
            continue
        if not label or len(label) > 40 or not label.isprintable():
            raise ValueError(f"请为第 {i} 个按钮填写 1–40 字的单行名称。")
        try:
            link = urlsplit(url)
            valid = (
                len(url) <= 2048 and url.isprintable() and not any(c.isspace() for c in url)
                and "\\" not in url and link.scheme in ("http", "https")
                and bool(link.hostname) and link.username is None and link.password is None
                and link.port != 0
            )
        except ValueError:
            valid = False
        if not valid:
            raise ValueError(f"请为第 {i} 个按钮填写有效的 HTTP 或 HTTPS 网址，网址中不能包含账号或密码。")
        buttons.append({"label": label, "url": url})
    return {"nonce": nonce, "title": title, "markdown": markdown,
            "buttons": buttons, "minReadSeconds": seconds}


def _button_fields(index):
    return f"""
    <div class="link-fields">
      <label>按钮 {index} 名称<input name="buttonLabel" maxlength="40" placeholder="例如：查看详情"></label>
      <label>网址<input name="buttonUrl" type="url" maxlength="2048" placeholder="https://"></label>
    </div>"""


def _item(row):
    title = escape(row["title"])
    withdrawn = row.get("withdrawnAt") is not None
    state = "已撤回" if withdrawn else "已发布"
    published = datetime.fromtimestamp(row["publishedAt"] / 1000, CST).strftime("%Y-%m-%d %H:%M")
    seconds = int(row["minReadSeconds"])
    reading = f"强制阅读 · {seconds} 秒" if seconds else "普通阅读"
    action = ""
    if not withdrawn:
        action = f"""
        <details class="withdraw"><summary>撤回公告</summary>
          <form action="{BASE}/withdraw" method="post">
            <input type="hidden" name="id" value="{int(row['id'])}">
            <p>撤回后，用户的历史公告和未读列表都会移除这条公告。</p>
            <button class="danger" type="submit">确认撤回</button>
          </form>
        </details>"""
    links = "".join(
        f'<li>{escape(button["label"])} <code>{escape(button["url"])}</code></li>'
        for button in row["buttons"]
    )
    return f"""
    <article><div class="item-title"><h3>{title}</h3>
      <span class="state{' inactive' if withdrawn else ''}">{state}</span></div>
      <p class="meta">{published} UTC+8 · {reading}</p>
      <details><summary>查看公告内容</summary><pre>{escape(row["markdown"])}</pre>
        {'<ul class="links">' + links + '</ul>' if links else ''}</details>
      {action}
    </article>"""


def render_admin(rows, nonce):
    history = "".join(_item(row) for row in sorted(rows, key=lambda row: row["id"], reverse=True))
    # Each disclosure adds the next pair in place and works with script disabled.
    buttons = ""
    for index in range(MAX_BUTTONS, 0, -1):
        label = "添加链接按钮" if index == 1 else "再添加一个按钮"
        buttons = (f'<details class="more"><summary>{label}</summary>'
                   + _button_fields(index) + buttons + '</details>')
    return _PAGE.substitute(
        base=BASE, nonce=escape(nonce, quote=True), buttons=buttons,
        title_limit=MAX_TITLE, body_limit=MAX_MARKDOWN,
        history=history or '<p class="empty">暂无已发布的公告。</p>',
    )


_PAGE = Template("""<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>公告管理 · TechPie</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#f6f6f8;color:#24212a;font:15px/1.55 Inter,"Noto Sans CJK SC",system-ui,sans-serif}
header{background:#fff;border-bottom:1px solid #dedee5}header>div,main{max-width:1192px;margin:auto;padding:0 32px}
header>div,.item-title{display:flex;align-items:center;justify-content:space-between;gap:12px}
header>div{min-height:64px}.brand{display:flex;align-items:center;gap:10px;font-weight:700;font-size:20px}
.mark{display:grid;place-items:center;background:#b53248;color:#fff;width:32px;height:32px;border-radius:10px;font-style:italic}
a{color:inherit;text-underline-offset:4px}.back,summary{font-weight:550;color:#48404c}
h1{font-size:clamp(28px,4vw,38px);letter-spacing:-.04em;margin:26px 0 20px}h2{font-size:20px;margin:0 0 16px}
h3{font-size:16px;margin:0;overflow-wrap:anywhere}.layout{display:grid;grid-template-columns:minmax(0,1.25fr) minmax(0,1fr);gap:16px;align-items:start;padding-bottom:36px}
section{min-width:0;padding:22px 24px;background:#fff;border:1px solid #e2e0e6;border-radius:14px}
label,legend{font-size:14px;font-weight:600}input:not([type=radio]):not([type=hidden]),textarea{display:block;width:100%;margin:5px 0 15px;padding:10px 12px;border:1px solid #c9c6ce;color:inherit;border-radius:8px;background:#fff;font:inherit}
textarea{min-height:172px;resize:vertical;line-height:1.5}fieldset{margin:10px 0 14px;padding:0;border:0}legend{margin-bottom:8px}
input[type=radio]{accent-color:#9b2d44;margin:0 5px 0 0}.choice{display:inline-flex;align-items:center;margin:0 16px 10px 0}
.seconds{display:none}.reading:has(input[value=required]:checked) .seconds{display:block}.seconds input{max-width:170px}
.hint,.meta,.empty{font-size:13px;color:#625d68}.hint{margin:6px 0 12px}.meta{margin:4px 0 9px}.links,.links code{overflow-wrap:anywhere}.link-fields{display:grid;grid-template-columns:2fr 3fr;gap:10px;margin-top:8px}
.more{margin:6px 0}summary{cursor:pointer;width:fit-content;max-width:100%;padding:4px 0}
.publish,.danger{background:#a42d45;color:#fff;border:0;border-radius:8px;padding:9px 16px;font:inherit;font-weight:600;cursor:pointer}
.publish{margin-top:8px}.danger{font-size:14px}.state{flex:none;font-size:12px;color:#713346;background:#f7e9ed;padding:2px 8px;border-radius:5px}.inactive{color:#59545f;background:#efedf0}
article{border-top:1px solid #ebe9ee;padding:15px 0}article:last-child{padding-bottom:0}pre{white-space:pre-wrap;overflow-wrap:anywhere;background:#f8f7f9;padding:12px;border-radius:8px}
.withdraw>summary{color:#963447}.withdraw p{font-size:14px;margin:4px 0 9px}:focus-visible{outline:2px solid #9b2d44;outline-offset:3px}
@media(max-width:760px){header>div,main{padding-left:16px;padding-right:16px}.layout{grid-template-columns:1fr}section{padding:18px}.link-fields{grid-template-columns:1fr;gap:0}}
</style></head><body>
<header><div><span class="brand"><span class="mark" aria-hidden="true">P</span>TechPie</span><a class="back" href="/dashboard/">遥测概览</a></div></header>
<main><h1>公告管理</h1><div class="layout">
<section aria-labelledby="create-heading"><h2 id="create-heading">新建公告</h2>
<form method="post" action="$base/create">
<input type="hidden" name="nonce" value="$nonce">
<label>标题<input name="title" required maxlength="$title_limit"></label>
<label>正文（Markdown）<textarea name="markdown" required maxlength="$body_limit" placeholder="支持标题、列表和 [链接文字](https://…)"></textarea></label>
<fieldset class="reading"><legend>阅读方式</legend>
<label class="choice"><input type="radio" name="readingType" value="normal" checked>普通阅读</label>
<label class="choice"><input type="radio" name="readingType" value="required">强制阅读</label>
<div class="seconds"><label>最短阅读时间（秒）<input type="number" name="minReadSeconds" min="1" max="3600" step="1" value="10"></label>
<p class="hint">达到设定时长并滚动到底部后，用户可以确认。</p></div></fieldset>
$buttons
<button class="publish" type="submit">发布给所有用户</button></form></section>
<section aria-labelledby="history-heading"><h2 id="history-heading">发布记录</h2>$history</section>
</div></main></body></html>""")
