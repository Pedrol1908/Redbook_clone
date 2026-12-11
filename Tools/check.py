
import os, re, json, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "Sources")
files = []
for base, dirs, fs in os.walk(SRC):
    for f in fs:
        if f.endswith(".swift"):
            files.append(os.path.join(base, f))
print("swift files", len(files))
loc = 0
problems = []

def strip_code(s):
    s = re.sub(r'"(?:\\.|[^"\\])*"', '""', s)
    s = re.sub(r"/\*.*?\*/", "", s, flags=re.S)
    s = re.sub(r"//[^\n]*", "", s)
    return s

declared = {}
for p in files:
    t = open(p, encoding="utf-8").read()
    loc += t.count("\n")
    c = strip_code(t)
    for open_ch, close_ch in (("{", "}"), ("(", ")"), ("[", "]")):
        if c.count(open_ch) != c.count(close_ch):
            problems.append("%s: unbalanced %s%s (%d vs %d)" % (os.path.basename(p), open_ch, close_ch, c.count(open_ch), c.count(close_ch)))
    for m in re.finditer(r"\b(struct|class|enum|protocol|actor)\s+([A-Za-z_][A-Za-z0-9_]*)", t):
        kind, name = m.group(1), m.group(2)
        if name in declared:
            problems.append("duplicate type %s in %s and %s" % (name, declared[name], p))
        declared[name] = p
print("declared types", len(declared), "LOC", loc)

WHITELIST = set("""
String Int Double CGFloat Bool Void URL URLSession URLSessionConfiguration Data Date UUID Error LocalizedError
View some any Self Codable Decodable Encodable Equatable Hashable Identifiable Sendable
Color Font Image Text VStack HStack ZStack ScrollView LazyVStack LazyVGrid ForEach NavigationStack NavigationLink
TabView Tab Section List Toggle Button Label ProgressView Spacer Divider Capsule Circle Rectangle RoundedRectangle
AnyShape Shape Layout ProposedViewSize Subviews CGRect CGSize CGPoint CGImageSource UIImage UIApplication
Any Decoder UInt64 UInt32 Int32 CFString CFDictionary CFData Float
NSCache ModelContainer ModelConfiguration Schema FetchDescriptor SortDescriptor ModelContext Query
Observable Environment State Bindable Modifier Content ViewModifier App Scene WindowGroup ToolbarItem
ToolbarItemPlacement ContentMode ProposedViewSize ControlSize Font.Weight
""".split())

used = set()
for p in files:
    t = open(p, encoding="utf-8").read()
    for m in re.finditer(r"(?::\s*)([A-Z][A-Za-z0-9_]*)", t):
        used.add(m.group(1))
    for m in re.finditer(r"->\s*([A-Z][A-Za-z0-9_]*)", t):
        used.add(m.group(1))

unknown = sorted(u for u in used if u not in declared and u not in WHITELIST)
print("possibly undefined types:", unknown)

# fixtures
for name in ("search", "detail", "comments"):
    p = os.path.join(ROOT, "Resources", "Fixtures", name + ".json")
    try:
        d = json.load(open(p, encoding="utf-8"))
        print("fixture", name, "ok code=", d.get("code"), "keys=", list(d.get("data", {}).keys()))
    except Exception as e:
        problems.append("fixture %s: %s" % (name, e))

# project.yml
yml = open(os.path.join(ROOT, "project.yml"), encoding="utf-8").read()
print("project.yml tabs:", "\t" in yml, "| has targets:", "targets:" in yml, "| swift:", re.search(r'SWIFT_VERSION: "(\S+)"', yml).group(1))
print("PROBLEMS:", problems if problems else "none")
