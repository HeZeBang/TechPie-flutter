import unittest
from html.parser import HTMLParser

from announcement_admin import parse_create, render_admin


NONCE = "c14ff994442d4c9fa92e127ccebc58eb"


def form(**overrides):
    return {
        "nonce": [NONCE], "title": ["服务调整"], "markdown": ["# 服务调整\r\n\r\n    代码"],
        "readingType": ["normal"], "minReadSeconds": ["10"], **overrides,
    }


class FormParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.forms = []
        self.form = None
        self.tags = []

    def handle_starttag(self, tag, attrs):
        self.tags.append(tag)
        fields = dict(attrs)
        if tag == "form":
            self.form = (fields, [])
            self.forms.append(self.form)
        if self.form and tag in ("input", "textarea", "button"):
            self.form[1].append(fields)

    def handle_endtag(self, tag):
        if tag == "form":
            self.form = None


class AnnouncementAdminTests(unittest.TestCase):
    def test_parses_normal_post_preserving_markdown_and_button_order(self):
        record = parse_create(form(
            buttonLabel=["说明", "", "反馈"], buttonUrl=["https://example.com/帮助", "", "http://example.test/report?a=1&b=2"],
        ))
        self.assertEqual(record["buttons"], [
            {"label": "说明", "url": "https://example.com/帮助"},
            {"label": "反馈", "url": "http://example.test/report?a=1&b=2"},
        ])
        self.assertEqual(record["minReadSeconds"], 0)
        self.assertEqual(record["markdown"], "# 服务调整\n\n    代码")
        self.assertEqual(record["nonce"], NONCE)

    def test_requires_a_finite_positive_duration_for_forced_reading(self):
        for value in ["1", "3600"]:
            self.assertEqual(parse_create(form(readingType=["required"], minReadSeconds=[value]))["minReadSeconds"], int(value))
        for value in ["", "-1", "0", "3601", "1.5", "1e1", "十"]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                parse_create(form(readingType=["required"], minReadSeconds=[value]))

    def test_rejects_malformed_or_unsupported_button_urls(self):
        for url in ["javascript:alert(1)", "//example.org", "https://", "https://user:secret@example.org",
                    "https://@server", "data:text/html,hi", "https://a:bad", "https://[invalid",
                    "https://example.com\n/path", "https://a\\b", "https://example.com/" + "a" * 2048]:
            with self.subTest(url=url[:30]), self.assertRaises(ValueError):
                parse_create(form(buttonLabel=["打开"], buttonUrl=[url]))
        for patch in [
            {"buttonLabel": [""], "buttonUrl": ["https://example.org"]},
            {"buttonLabel": ["打开"], "buttonUrl": []},
            {"buttonLabel": ["打开"], "buttonUrl": [""]},
            {"buttonLabel": ["打开"] * 9, "buttonUrl": ["https://example.org"] * 9},
        ]:
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                parse_create(form(**patch))

    def test_rejects_invalid_nonce_duplicate_scalar_unknown_field_and_blank_content(self):
        for patch in [{"nonce": ["0"]}, {"nonce": [NONCE, NONCE]}, {"title": ["one", "two"]},
                      {"title": ["\n"]}, {"title": ["a\nb"]}, {"markdown": ["\r\n "]},
                      {"markdown": ["a" * 12001]}, {"readingType": ["restricted"]}, {"error": ["bad"]}]:
            with self.subTest(fields=list(patch)), self.assertRaises(ValueError):
                parse_create(form(**patch))

    def test_create_form_validates_and_publishes_as_explicit_post(self):
        html = render_admin([], NONCE)
        parser = FormParser()
        parser.feed(html)
        attrs, inputs = parser.forms[0]
        self.assertEqual(attrs["method"], "post")
        self.assertEqual(attrs["action"], "/dashboard/announcements/create")
        self.assertEqual(sum(x.get("name") == "buttonUrl" for x in inputs), 8)
        self.assertIn({"type": "hidden", "name": "nonce", "value": NONCE}, inputs)
        self.assertIn("暂无已发布的公告。", html)

    def test_published_and_withdrawn_rows_escape_content_and_only_active_can_withdraw(self):
        active = dict(id=1, title='标题 <script>', publishedAt=0, withdrawnAt=None,
                      markdown='<img src=x onerror="alert(1)">', minReadSeconds=30,
                      buttons=[{"label": '<b>按钮', "url": 'https://example.org/?q=<tag>'}])
        old = dict(active, id=2, title="旧公告", withdrawnAt=1234)
        html = render_admin([active, old], NONCE)
        parser = FormParser()
        parser.feed(html)
        self.assertNotIn("script", parser.tags)
        self.assertNotIn("img", parser.tags)
        self.assertIn("&lt;b&gt;按钮", html)
        self.assertIn("q=&lt;tag&gt;", html)
        self.assertIn("强制阅读 · 30 秒", html)
        self.assertLess(html.index("旧公告"), html.index("标题 &lt;script&gt;"))
        self.assertIn("已撤回", html)
        self.assertEqual(len(parser.forms), 2)
        form_attrs, inputs = parser.forms[-1]
        self.assertEqual(form_attrs["action"], "/dashboard/announcements/withdraw")
        self.assertIn({"type": "hidden", "name": "id", "value": "1"}, inputs)
        self.assertIn("确认撤回", html)


if __name__ == "__main__":
    unittest.main()
