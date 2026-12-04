#!/usr/bin/env python3

import sys
import ruamel.yaml
from datetime import timedelta


def usage():
    print("usage: ./replace-changelog-entry.py version_replacing path_to_changelog_file path_to_new_changelog_entry")
    exit(1)


def take_trailing_release_comments(changelog):
    # After `changes: []`, ruamel stores indented release comments and any
    # unindented file footer together on the outer sequence.
    end = changelog.ca.end
    count = 0
    for index, token in enumerate(end):
        if token.value.strip():
            if token.column == 0:
                break
            count = index + 1
    comments = end[:count]
    del end[:count]
    return comments


if len(sys.argv) != 4:
    usage()

version_drafting = sys.argv[1]
changelog_path = sys.argv[2]
new_changelog_entry_path = sys.argv[3]


with open(changelog_path, 'r') as file:
    changelog = file.read()

yaml = ruamel.yaml.YAML()
yaml.indent(sequence=4, offset=2)
yaml.preserve_quotes = True
parsed = yaml.load(changelog)
last = parsed[-1]
replacing = last.get('version') == version_drafting

# Weekly releases are scheduled on Tuesday so we use the previous published weekly to find the next Tuesday

prev = parsed[-2] if replacing else last
weeks_since_prev = int(version_drafting.split('.')[1]) - int(str(prev.get('version')).split('.')[1])

release_date = prev.get('date') + timedelta(days=1)
while release_date.weekday() != 1:
    release_date += timedelta(days=1)

release_date += timedelta(weeks=weeks_since_prev - 1)

with open(new_changelog_entry_path, 'r') as file:
    new_changelog_entry = file.read()

new_changelog_yaml_entry = yaml.load(new_changelog_entry)
entry = new_changelog_yaml_entry[0]
entry['date'] = release_date

trailing_comments = take_trailing_release_comments(parsed) if last.get('changes') == [] else []
if replacing:
    parsed[-1] = entry
else:
    parsed.append(entry)
    if trailing_comments:
        # These belong to the previous release, so emit them before the new one.
        parsed.ca.items[len(parsed) - 1] = [None, trailing_comments, None, None]

# A standalone draft with an empty changes list keeps its PR comments here.
parsed.ca.end[:0] = new_changelog_yaml_entry.ca.end

yaml.dump(parsed, sys.stdout)
