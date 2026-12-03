
import os, re
ROOT = r"D:/DSH wrokspace/Application/xhsclone"
docs = [os.path.join(ROOT,"README.md")] + [os.path.join(ROOT,"Docs",f) for f in os.listdir(os.path.join(ROOT,"Docs"))]
missing = []
checked = 0
for d in docs:
    t = open(d, encoding="utf-8").read()
    for m in re.finditer(r"\`([A-Za-z0-9_./\-]+\.(?:swift|json|js|plist|md|txt|yml|xcassets))\`", t):
        p = m.group(1)
        checked += 1
        cands = [os.path.join(ROOT, p), os.path.join(ROOT, "Sources", p), os.path.join(ROOT, "Resources", p)]
        if not any(os.path.exists(c) for c in cands):
            missing.append((os.path.basename(d), p))
print("doc path refs", checked, "missing", missing)

# 未使用的类型（声明了但没被引用）
src = {}
for base, _, fs in os.walk(os.path.join(ROOT,"Sources")):
    for f in fs:
        if f.endswith(".swift"):
            src[os.path.join(base,f)] = open(os.path.join(base,f), encoding="utf-8").read()
alltext = "\n".join(src.values())
decls = set(re.findall(r"\b(?:struct|class|enum|protocol|actor)\s+([A-Z][A-Za-z0-9_]*)", alltext))
unused = sorted(d for d in decls if len(re.findall(r"\b"+re.escape(d)+r"\b", alltext)) <= 1)
print("declared", len(decls), "unused", unused)
print("files", len(src))
