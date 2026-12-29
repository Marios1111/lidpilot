"""Check the marked links in the static page before stable publication."""

from html.parser import HTMLParser
from pathlib import Path
import sys


class ReleaseLinks(HTMLParser):
    def __init__(self, dmg_url, notes_url):
        super().__init__()
        self.expected = {"hero": dmg_url, "install": dmg_url, "notes": notes_url}
        self.seen = set()

    def handle_starttag(self, tag, attrs):
        if tag != "a":
            return
        roles = [value for name, value in attrs if name == "data-release-link"]
        if not roles:
            return
        if len(roles) != 1 or roles[0] not in self.expected:
            raise ValueError("unknown or ambiguous data-release-link on stable page")
        role = roles[0]
        if role in self.seen:
            raise ValueError(f"duplicate stable {role} link")
        # A browser can use the first href when a duplicate is present.
        if [value for name, value in attrs if name == "href"] != [self.expected[role]]:
            raise ValueError(f"stable {role} link must point to {self.expected[role]}")
        self.seen.add(role)

    def verify(self, page):
        self.feed(page)
        self.close()
        for role in self.expected:
            if role not in self.seen:
                raise ValueError(f"missing stable {role} link")


if __name__ == "__main__":
    index, dmg, notes = sys.argv[1:]
    try:
        ReleaseLinks(dmg, notes).verify(Path(index).read_text(encoding="utf-8"))
    except (ValueError, OSError) as exc:
        sys.exit(str(exc))
