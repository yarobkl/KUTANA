"""Build the offline city index from GeoNames cities500.zip (CC BY 4.0)."""
import collections, json, sys, unicodedata, zipfile
from pathlib import Path
codes = 'AO BI CM CF CG CD GA GQ RW ST TD'.split()
cities = {code: {} for code in codes}
with zipfile.ZipFile(sys.argv[1]) as archive, archive.open('cities500.txt') as source:
    for row in source:
        f = row.decode('utf-8').rstrip('\n').split('\t')
        if f[8] not in cities or f[6] != 'P' or f[7] in ('PPLX','PPLH','PPLQ','PPLW'):
            continue
        name = f[1]
        if f[0] == '2427123': name = 'N’Djamena'
        if f[0] == '2255414': name = 'Pointe-Noire'
        key = ''.join(c for c in unicodedata.normalize('NFKD',name.casefold()) if c.isalnum())
        rank = (f[7] == 'PPLC', int(f[14] or 0), name)
        group = cities[f[8]]
        if key not in group or rank > group[key]: group[key] = rank
payload = {code: [row[2] for row in sorted(group.values(),reverse=True)] for code,group in cities.items()}
assert all(payload.values()) and 'Brazzaville' in payload['CG'] and 'Kinshasa' in payload['CD']
Path('iOS/KUTANA/Resources/KutanaCentralAfricaCities.json').write_text(json.dumps(payload,ensure_ascii=False,separators=(',',':'))+'\n')
print({code:len(rows) for code,rows in payload.items()})
