#!/bin/sh
# Check source-localized Chinese keys against the English tables.  This uses only macOS tools.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
exec /usr/bin/python3 - "$ROOT" <<'PY'
import json
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(sys.argv[1])
HAN = re.compile(r'[\u3400-\u9fff]')
PLACEHOLDER = '\ufffc'
FORMAT = r'(?:%(?:\d+\$)?(?:[-+# 0]*\d*(?:\.\d+)?(?:ll|l|z|h)?[diuoxXfFeEgGaAcCsSp@]|%)|\$\{[A-Za-z_][A-Za-z_0-9]*\})'
# These SwiftUI initializers and modifiers accept a LocalizedStringKey as their first argument.
SWIFTUI = {
    'Text', 'TextField', 'SecureField', 'Button', 'Toggle', 'Label', 'Section',
    'LabeledContent', 'Picker', 'GroupBox', 'Link', 'Menu', 'DisclosureGroup', 'Stepper',
    'Slider', 'help', 'accessibilityLabel', 'accessibilityHint', 'accessibilityValue',
    'navigationTitle', 'alert', 'confirmationDialog', 'configurationDisplayName',
    'description', 'Summary',
}
# Intents have a separate table and the widget is a separate bundle.
TABLES = {
    'app': root / 'Resources/App/Localization/en.lproj/Localizable.strings',
    'widget': root / 'Resources/Widget/en.lproj/Localizable.strings',
    'intent': root / 'Resources/Widget/en.lproj/HalcyonIntents.strings',
    'shortcuts': root / 'Resources/Widget/en.lproj/AppShortcuts.strings',
}

def duplicate_localization_keys(source):
    """Return (line, key, first_line) for each repeated strings-table key."""
    tokens = []
    i = 0
    line = 1
    while i < len(source):
        char = source[i]
        if char.isspace():
            if char == '\n':
                line += 1
            i += 1
            continue
        if source.startswith('//', i):
            end = source.find('\n', i + 2)
            if end < 0:
                break
            i = end
            continue
        if source.startswith('/*', i):
            end = source.find('*/', i + 2)
            if end < 0:
                break
            line += source.count('\n', i, end + 2)
            i = end + 2
            continue
        if char == '"':
            start = i
            string_line = line
            i += 1
            terminated = False
            while i < len(source):
                if source[i] == '\\':
                    if i + 1 < len(source):
                        if source[i + 1] == '\n':
                            line += 1
                        i += 2
                    else:
                        i += 1
                elif source[i] == '"':
                    i += 1
                    terminated = True
                    break
                else:
                    if source[i] == '\n':
                        line += 1
                    i += 1
            if terminated:
                tokens.append(('string', source[start:i], string_line))
            else:
                tokens.append(('other', '', string_line))
            continue
        if char in '=;':
            tokens.append(('symbol', char, line))
        else:
            tokens.append(('other', char, line))
        i += 1

    first_lines = {}
    duplicates = []
    for index in range(len(tokens) - 3):
        key_token, equals, value_token, semicolon = tokens[index:index + 4]
        if (key_token[0] != 'string' or equals[:2] != ('symbol', '=') or
                value_token[0] != 'string' or semicolon[:2] != ('symbol', ';')):
            continue
        try:
            key = json.loads(key_token[1])
        except ValueError:
            continue
        key_line = key_token[2]
        if key in first_lines:
            duplicates.append((key_line, key, first_lines[key]))
        else:
            first_lines[key] = key_line
    return duplicates


def read_table(path):
    try:
        raw = path.read_text(encoding='utf-8')
        duplicates = duplicate_localization_keys(raw)
        if duplicates:
            for line, key, first_line in duplicates:
                print(f'{path.relative_to(root)}:{line}: duplicate localization key: '
                      f'{key} (first at line {first_line})', file=sys.stderr)
            sys.exit(1)
        result = subprocess.run(['/usr/bin/plutil', '-convert', 'json', '-o', '-', str(path)],
                                check=True, capture_output=True, text=True)
        data = json.loads(result.stdout)
        if not isinstance(data, dict) or any(not isinstance(k, str) or not isinstance(v, str)
                                             for k, v in data.items()):
            raise ValueError('expected a dictionary of strings')
        if any(not value or HAN.search(value) for value in data.values()):
            raise ValueError('English values must be nonempty and must not contain Chinese text')
        return data
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        print(f'{path.relative_to(root)}: invalid or missing strings table: {error}', file=sys.stderr)
        sys.exit(1)

tables = {name: read_table(path) for name, path in TABLES.items()}

def string_end(source, start):
    """Return (end, key, nested expressions) for a Swift quoted literal at start."""
    triple = source.startswith('"""', start)
    quote = '"""' if triple else '"'
    i = start + len(quote)
    key = []
    expressions = []
    while i < len(source):
        if source.startswith(quote, i):
            return i + len(quote), ''.join(key), expressions
        if source.startswith('\\(', i):
            begin = i + 2
            i = begin
            depth = 1
            while i < len(source) and depth:
                if source[i] == '"':
                    i, _, _ = string_end(source, i)
                elif source.startswith('//', i):
                    end = source.find('\n', i)
                    i = len(source) if end < 0 else end
                elif source.startswith('/*', i):
                    end = source.find('*/', i + 2)
                    i = len(source) if end < 0 else end + 2
                else:
                    if source[i] == '(':
                        depth += 1
                    elif source[i] == ')':
                        depth -= 1
                    i += 1
            expressions.append((begin, source[begin:i - 1]))
            key.append(PLACEHOLDER)
        elif source[i] == '\\' and i + 1 < len(source):
            escapes = {'n': '\n', 'r': '\r', 't': '\t', '0': '\0', '"': '"', '\\': '\\'}
            key.append(escapes.get(source[i + 1], source[i + 1]))
            i += 2
        else:
            key.append(source[i])
            i += 1
    raise ValueError('unterminated Swift string literal')

def tokens(source, base=0):
    """Lex comments, strings and delimiters; Swift interpolation is inspected recursively."""
    i = 0
    while i < len(source):
        if source[i].isspace():
            i += 1
        elif source.startswith('//', i):
            end = source.find('\n', i)
            i = len(source) if end < 0 else end
        elif source.startswith('/*', i):
            i += 2
            depth = 1
            while i < len(source) and depth:
                if source.startswith('/*', i):
                    depth += 1
                    i += 2
                elif source.startswith('*/', i):
                    depth -= 1
                    i += 2
                else:
                    i += 1
        elif source[i] == '"':
            start = i
            i, key, nested = string_end(source, i)
            yield ('string', key, base + start, nested)
        elif source[i].isalpha() or source[i] == '_':
            start = i
            i += 1
            while i < len(source) and (source[i].isalnum() or source[i] == '_'):
                i += 1
            yield ('word', source[start:i], base + start, None)
        else:
            yield ('punct', source[i], base + i, None)
            i += 1

def matching_key(key, table):
    if PLACEHOLDER not in key:
        return key if key in table else None
    pattern = '^' + FORMAT.join(re.escape(part) for part in key.split(PLACEHOLDER)) + '$'
    matches = [candidate for candidate in table if re.match(pattern, candidate)]
    return matches[0] if matches else None

def localized_key_helpers(source):
    """Find unambiguous same-file functions whose first, unlabeled argument is a key."""
    stream = [(kind, value) for kind, value, _, _ in tokens(source)]
    declarations = {}
    for i in range(len(stream) - 7):
        if stream[i][1] != 'func' or stream[i + 1][0] != 'word' or stream[i + 2][1] != '(':
            continue
        name = stream[i + 1][1]
        parameter = stream[i + 3:i + 8]
        typed_key = (len(parameter) == 5 and parameter[0][1] == '_'
                     and parameter[1][0] == 'word' and parameter[2][1] == ':'
                     and parameter[3][1] == 'LocalizedStringKey'
                     and parameter[4][1] in (',', ')'))
        declarations.setdefault(name, []).append(typed_key)
    return {name for name, overloads in declarations.items() if all(overloads)}

missing = []
unlocalized = []
used = set()

def check(path, source, fragment=None, base=0, helpers=None):
    if fragment is None:
        fragment = source
    if helpers is None:
        helpers = localized_key_helpers(source)
    # Each frame holds its delimiter, callee, argument number and tokens in that argument.
    stack = []
    previous = None
    for kind, value, pos, nested in tokens(fragment, base):
        if kind == 'punct' and value in '([{':
            name = previous[1] if value == '(' and previous and previous[0] == 'word' else ''
            stack.append([value, name, 0, []])
        elif kind == 'punct' and value in ')]}':
            if stack:
                stack.pop()
        elif kind == 'punct' and value == ',' and stack:
            stack[-1][2] += 1
            stack[-1][3] = []
        elif kind == 'string':
            if HAN.search(value):
                line = source.count('\n', 0, pos) + 1
                line_text = source.splitlines()[line - 1]
                ignored = re.search(r'//\s*localization-ignore:\s*\S', line_text)
                frame = stack[-1] if stack and stack[-1][0] == '(' else None
                callee = frame[1] if frame else ''
                args = frame[3] if frame else []
                labeled = len(args) >= 2 and args[-1] == ':'
                label = args[-2] if labeled else ''
                shortcut_frame = next((item for item in reversed(stack)
                                       if item[1] == 'AppShortcut'), None)
                phrase = shortcut_frame is not None and shortcut_frame[3][-2:] == ['phrases', ':']
                # A conditional, concatenation or other String expression selects a verbatim
                # SwiftUI overload, not the localizing literal overload.
                literal_end, _, _ = string_end(fragment, pos - base)
                following = fragment[literal_end:].lstrip()
                at_boundary = following.startswith((')', ','))
                direct = not args and at_boundary
                # Charts' .value label is a LocalizedStringKey only in a mark initializer;
                # unrelated functions named value are not assumed to localize.
                chart_label = (callee == 'value' and len(stack) >= 2
                               and stack[-2][0] == '('
                               and stack[-2][1] in ('LineMark', 'PointMark', 'RuleMark', 'AreaMark'))
                prompt = callee == 'searchable' and label == 'prompt'
                # Constructing a key from an interpolated runtime String loses its format key.
                # Plain literal conditional arms remain valid individual lookup keys.
                key_constructor = (callee == 'LocalizedStringKey' and frame[2] == 0
                                   and PLACEHOLDER not in value and
                                   (direct or (args and args[-1] in ('?', ':')
                                               and following.startswith((':', ')')))))
                localized = phrase or key_constructor or (
                    callee == 'String' and args == ['localized', ':'] and at_boundary
                ) or (prompt and args == ['prompt', ':'] and at_boundary) or (direct and (
                    (callee in ('NSLocalizedString', 'LocalizedStringResource') and frame[2] == 0)
                    or (callee in SWIFTUI and frame[2] == 0)
                    or (callee in helpers and frame[2] == 0)
                    or (chart_label and frame[2] == 0)
                ))
                table = ('shortcuts' if phrase else 'intent' if callee in (
                    'LocalizedStringResource', 'Summary') and '/Intents/' in str(path) else (
                    'widget' if 'HalcyonWidget' in path.parts else 'app'))
                # String(localized:..., table: "HalcyonIntents") also uses the intent table.
                if callee == 'String' and frame and 'table: "HalcyonIntents"' in fragment[
                    max(0, pos - base):min(len(fragment), pos - base + 250)]:
                    table = 'intent'
                if localized:
                    match = matching_key(value, tables[table])
                    if match is None:
                        missing.append((path, line, value.replace(PLACEHOLDER, '%<argument>'), table))
                    else:
                        used.add((table, match))
                elif not ignored:
                    unlocalized.append((path, line, value.replace(PLACEHOLDER, '%<argument>')))
            for offset, expression in nested:
                check(path, source, expression, base + offset, helpers)
        elif stack:
            stack[-1][3].append(value)
        previous = (kind, value)

def self_test():
    """Guard against treating arbitrary String expressions as localizable keys."""
    assert duplicate_localization_keys('"甲" = "A"; "甲" = "B";') == [(1, '甲', 1)]
    assert duplicate_localization_keys('/* "甲" = "A"; */\n"甲" = "B";') == []
    catalog = tables['app']
    tables['app'] = {'甲': 'A', '乙': 'B'}
    cases = [
        ('func note(_ text: LocalizedStringKey) {} note("甲")', set(), set()),
        ('func note(_ text: String) {} note("甲")', set(), {'甲'}),
        ('func note(_ text: LocalizedStringKey) {} func note(_ text: String) {} note("甲")',
         set(), {'甲'}),
        ('Text(LocalizedStringKey(flag ? "甲" : "乙"))', set(), set()),
        ('Text(flag ? "甲" : "乙")', set(), {'甲', '乙'}),
        ('Text(flag ? dynamic : "甲")', set(), {'甲'}),
        (r'Text(LocalizedStringKey("甲 \(number)"))', set(), {'甲 %<argument>'}),
        ('Text(verbatim: "甲")', set(), {'甲'}),
        ('LineMark(x: .value("甲", point))', set(), set()),
        ('.value("甲", point)', set(), {'甲'}),
        ('.searchable(text: $q, prompt: "甲")', set(), set()),
        ('.searchable(text: $q, placement: "甲")', set(), {'甲'}),
        ('func note(_ text: LocalizedStringKey) {} note("丙")', {'丙'}, set()),
    ]
    try:
        for source, expected_missing, expected_unlocalized in cases:
            missing.clear()
            unlocalized.clear()
            used.clear()
            check(pathlib.Path('Sources/HalcyonApp/CheckerFixture.swift'), source)
            actual_missing = {item[2] for item in missing}
            actual_unlocalized = {item[2] for item in unlocalized}
            if (actual_missing, actual_unlocalized) != (expected_missing, expected_unlocalized):
                raise ValueError(f'localization checker self-test failed for {source!r}: '
                                 f'missing={actual_missing}, unlocalized={actual_unlocalized}')
    finally:
        tables['app'] = catalog
        missing.clear()
        unlocalized.clear()
        used.clear()

self_test()

# FanController's Chinese reasons are wire values from the resource-free privileged helper;
# the app translates them on receipt. Other diagnostic-only HalcyonPlatform files are not UI sources.
files = sorted((root / 'Sources/HalcyonApp').rglob('*.swift'))
files += sorted((root / 'Sources/HalcyonCore').rglob('*.swift'))
files += sorted((root / 'Sources/HalcyonUI').rglob('*.swift'))
files += sorted((root / 'Sources/HalcyonWidget').rglob('*.swift'))
files += [root / 'Sources/HalcyonPlatform' / directory / name for directory, name in (
    ('Helper', 'FanHelperClient.swift'), ('SMC', 'HardwareMonitor.swift'),
    ('Helper', 'HelperInstallation.swift'), ('Sensors', 'TemperatureSensorCatalog.swift'))]
files += sorted((root / 'Sources/HalcyonPlatform/DailyTools').glob('*.swift'))
for file in files:
    try:
        source = file.read_text(encoding='utf-8')
        check(file.relative_to(root), source)
    except (OSError, ValueError) as error:
        print(f'{file.relative_to(root)}: cannot scan: {error}', file=sys.stderr)
        sys.exit(1)

for path, line, key, table in missing:
    print(f'{path}:{line}: missing English {table} key: {key}')
for path, line, value in unlocalized:
    print(f'{path}:{line}: Chinese literal outside a recognized localization API: {value}')
print(f'Localization: {len(tables["app"])} app, {len(tables["widget"])} widget, '
      f'{len(tables["intent"])} intent, {len(tables["shortcuts"])} shortcut English entries; '
      f'{len(used)} source keys matched; {len(missing)} missing, {len(unlocalized)} unlocalized.')
if missing or unlocalized:
    sys.exit(1)
PY
