"""What the commands say of one path, as rows: the Kept page and a wiped file show the same."""

from . import model
from .widgets import Group, Gtk, button, copy, label, row

SURVIVES = {"persistent": "good", "ephemeral": "bad", "mixed": "unclear", "unverified": "bad", "unknown": "unclear"}
BACKUP = {"included": "good", "partial": "unclear", "excluded": "warning", "not-configured": "warning", "unknown": "unclear"}


def _survives(tr, facts, asked):
    word = facts.classification if facts.classification in SURVIVES else "unknown"
    why = []
    if model.leads_elsewhere(asked, facts.path):
        why.append(tr("check.leads", path=model.shown(asked)))
    if facts.exists == "no":
        why.append(tr("check.missing"))
    elif facts.exists != "yes":
        why.append(tr("check.unreadable"))
    if facts.link is not None:
        why.append(tr("check.link", target=model.shown(facts.link)))
    why.append(tr("check.why_" + word))
    if facts.mechanism:
        why.append(tr("check.how", how=model.shown(facts.mechanism)))
    if facts.source and facts.mount:
        why.append(tr("app.path.on", source=model.shown(facts.source), mount=model.shown(facts.mount), type=facts.fs_type or "?"))
    if facts.classification == "mixed" and facts.kept_inside:
        inside = ", ".join(model.shown(path) for path in facts.kept_inside[:6])
        why.append(tr("check.inside", paths=inside + (", …" if len(facts.kept_inside) > 6 else "")))
    if facts.unknown_inside:
        why.append(tr("check.unknown_inside"))
    if facts.declared_in:
        modules = ", ".join(facts.declared_in)
        if facts.inside_declared:
            why.append(tr("check.part_of", path=model.shown(facts.inside_declared), modules=modules))
        else:
            why.append(tr("check.from", modules=modules))
    return word, why


def _backed_up(tr, facts, backup):
    word = facts.backup_coverage if facts.backup_coverage in BACKUP else "unknown"
    why = []
    if word != "not-configured":
        if facts.backup_reason:
            why.append(model.shown(facts.backup_reason))
        if backup.last_result and backup.last_result != "success":
            why.append(tr("backup.failed", result=model.clean(backup.last_result)))
        why.append(tr("backup.last", when=model.when(backup.last_success)) if backup.last_success else tr("backup.never"))
        why.append(tr("check.last_check", when=model.when(backup.last_check)) if backup.last_check else tr("check.last_check_unknown"))
        why.append(tr("check.no_proof"))
    return word, why


def answer_rows(tr, check):
    """The rows for a PathCheck: waiting, what went wrong, or the answer."""
    source = check.source
    if source.loading:
        return [row(tr("check.loading"), kind="waiting")]
    if source.error:
        failed = row(tr("error.prefix", error=source.error), kind="bad", selectable=True)
        failed.add_suffix(button(tr("error.again"), check.again))
        return [failed]
    if source.data is None:
        return []
    facts, backup = source.data.facts, source.data.backup
    path = row(tr("app.path.title"), model.shown(facts.path), selectable=True)
    path.add_css_class("property")
    path.add_suffix(button("", lambda: copy(path, facts.path), "flat", icon_name="edit-copy-symbolic", tooltip=tr("app.path.copy")))
    rows = [path]
    for question, prefix, kinds, (word, why) in (
        ("check.survives", "check.survives_", SURVIVES, _survives(tr, facts, check.asked)),
        ("check.backed_up", "check.backup_", BACKUP, _backed_up(tr, facts, backup)),
    ):
        rows.append(row(f"{tr(question)}: {tr(prefix + word)}", "\n".join(why), kinds[word], selectable=True))
    return rows


def keep_group(tr, check):
    """The keep.nix entry for a path that was read, with Copy, or why there's none."""
    group = Group(tr("app.keep.title"))
    if check.source.data is None:
        group.set_visible(False)
        return group
    facts = check.source.data.facts
    refusal = facts.refusal()
    if refusal:
        group.fill([row(tr("keep." + refusal), kind="unclear")])
        return group
    keep = facts.keep
    rows = []
    if keep.list == "directories":
        rows.append(row(tr("keep.whole_folder", folder=model.shown(facts.path)), kind="warning"))
    entry = label(keep.entry, "monospace", selectable=True, margin_top=12, margin_bottom=12, margin_start=12, margin_end=12)
    entry.update_property([Gtk.AccessibleProperty.DESCRIPTION], [tr("app.keep.title")])
    rows.append(Gtk.ListBoxRow(child=entry, activatable=False))
    group.fill(rows)
    group.set_description(tr("keep.where", list=keep.list) + "\n\n" + tr("keep.carry_over"))
    group.set_header_suffix(button(tr("keep.copy"), lambda: copy(group, keep.entry), icon_name="edit-copy-symbolic"))
    return group
