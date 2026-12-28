"""The app's words: the Ephemeral panel's own, and the few that are only here."""

import json
import re


class Words:
    def __init__(self, path):
        with open(path, encoding="utf-8") as file:
            self._words = json.load(file)

    def _find(self, key):
        at = self._words
        for part in key.split("."):
            at = at[part]
        return at

    def __call__(self, key, count=None, **values):
        """The words for key, with {name} filled in; count picks between one and other."""
        text = self._find(key)
        if isinstance(text, dict):
            text = text["one" if count == 1 else "other"]
        if count is not None:
            values["count"] = count
        # one pass, so a value with {braces} of its own stays as it is
        return re.sub(r"\{(\w+)\}", lambda m: str(values.get(m[1], m[0])), text)
