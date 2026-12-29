"""Finds a crash that the tests can't: run it after every release build.

    python tool/check_release.py

R8 makes the APK smaller by removing code nobody seems to use. Some libraries
make their objects by name, so R8 can't see that. This lists the classes that a
library asked to keep, but that can't be made anymore because R8 removed their
constructor. Version 0.8.0 closed as soon as it was opened because of one.
"""
import pathlib
import sys

folder = pathlib.Path(__file__).parent.parent / 'build/app/outputs/mapping/release'

# Kept by name, with everything in them that must stay.
kept = {line.strip() for line in open(folder / 'seeds.txt', encoding='utf-8') if ':' not in line}
removed, name = set(), ''
for line in open(folder / 'usage.txt', encoding='utf-8'):
    if not line.startswith(' '):
        name = line.strip().rstrip(':')
    elif line.split(' void ')[-1].strip() == '<init>()' and name in kept:
        removed.add(name)

# These are made by name when the app starts, or when it uses a part of Google's code.
needed = [n for n in sorted(removed) if n.endswith('_Impl') or n.endswith('InputMerger') or n.endswith('Registrar')]
print(f'{len(kept)} classes kept by name, {len(removed)} of them without their constructor')
for n in sorted(removed):
    print('  MISSING' if n in needed else '  look at', n)
sys.exit(1 if needed else 0)
