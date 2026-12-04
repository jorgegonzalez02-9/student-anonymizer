#!/usr/bin/env python3
"""Genera los .strings de cada idioma y comprueba que no falta ningún texto.

Los textos están en Resources/Localization/<idioma>.txt, una línea por texto y en el mismo orden que es.txt.
Uso: localize.py <carpeta Resources de la app>   (sin argumentos solo comprueba)
"""
import glob, os, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
read = lambda l: [x for x in open(os.path.join(root, "Resources/Localization", l + ".txt"), encoding="utf-8").read().split("\n") if x]
es = read("es")
used = []
for f in glob.glob(os.path.join(root, "Sources/Anon*/*.swift")):
    used += re.findall(r'\btr\(\s*"((?:[^"\\]|\\.)*)"', open(f, encoding="utf-8").read())
missing = sorted(set(used) - set(es))
extra = sorted(set(es) - set(used))
bad = []
out = {}
spec = lambda s: re.findall(r"%(?:ld|d|@)", s)
for lang in ("en", "ca"):
    tr = read(lang)
    if len(tr) != len(es):
        bad.append(f"{lang}: {len(tr)} líneas, hacen falta {len(es)}")
    for k, v in zip(es, tr):
        if spec(k) != spec(v):
            bad.append(f"{lang}: los huecos no coinciden: «{k}» → «{v}»")
    out[lang] = list(zip(es, tr))
for m in missing: print("SIN TRADUCIR:", m)
for e in extra: print("SOBRA:", e)
for b in bad: print("ERROR:", b)
if missing or bad: sys.exit(1)
services = {"es": ("Anonimizar texto", "Revelar nombres"), "en": ("Anonymize text", "Reveal names"), "ca": ("Anonimitzar text", "Revelar noms")}
names = {"es": "Anonimizador de Alumnos", "en": "Student Anonymizer", "ca": "Anonimitzador d'Alumnes"}
notices = {"es": "Software libre (EUPL-1.2). Los datos nunca salen de este Mac.", "en": "Free software (EUPL-1.2). Your data never leaves this Mac.",
           "ca": "Programari lliure (EUPL-1.2). Les dades no surten mai d'aquest Mac."}
q = lambda s: s.replace("\\", "\\\\").replace('"', '\\"')
if len(sys.argv) > 1:
    out["es"] = [(k, k) for k in es]
    for lang, pairs in out.items():
        d = os.path.join(sys.argv[1], lang + ".lproj")
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "Localizable.strings"), "w", encoding="utf-8") as f:
            for k, v in pairs: f.write(f'"{q(k)}" = "{q(v)}";\n')
        with open(os.path.join(d, "ServicesMenu.strings"), "w", encoding="utf-8") as f:
            for k, v in zip(services["es"], services[lang]): f.write(f'"{q(k)}" = "{q(v)}";\n')
        with open(os.path.join(d, "InfoPlist.strings"), "w", encoding="utf-8") as f:
            f.write(f'"CFBundleDisplayName" = "{names[lang]}";\n')
            f.write(f'"NSHumanReadableCopyright" = "{q(notices[lang])}";\n')
print(f"Textos: {len(es)} · idiomas: es, en, ca")
