"""Builds data/colleges/*.json for the Academics tab: one small file per state, loaded only when a student picks that state.

Usage: python tools/build-colleges.py IPEDS.duckdb AISHE_DIR AICTE.json
  IPEDS.duckdb  US Department of Education data (IPEDS), as packaged by the `scipeds` Python package (scipeds.download_db()).
  AISHE_DIR     folder with college.xlsx, university.xlsx and standalone.xlsx, the directory exports from India's AISHE portal.
  AICTE.json    AICTE-approved institutes with their courses, 2025-26 (github.com/anburocky3/indian-colleges-data, MIT).
Needs: duckdb, pandas, openpyxl.

File format: {"c":[program titles], "u":[affiliating universities], "i":[[id, name, place, type, website, founded, affiliation index or -1, [program index, level bits, ...], other names]]}
Level bits: 1 certificate/diploma, 2 associate, 4 bachelor's, 8 master's, 16 doctorate, 32 postgraduate certificate/diploma.
"""
import collections, difflib, json, pathlib, re, sys

import duckdb, openpyxl

OUT = pathlib.Path(__file__).resolve().parent.parent / 'data' / 'colleges'
OUT.mkdir(parents=True, exist_ok=True)
SMALL = {'and', 'of', 'the', 'for', 'in', 'at', 'to', 'with', 'on', 'by', 'a', 'an'}
KEEP = {'IT', 'AI', 'VLSI', 'BCA', 'BBA', 'MBA', 'MCA', 'PGDM', 'PGCM', 'BMS', 'BBM', 'BFA', 'IOT', 'UG', 'PG', 'II', 'III', 'IV', 'ITI', 'IIT', 'NIT',
        'IIIT', 'IIM', 'MBBS', 'BHMS', 'BAMS', 'CAD', 'CAM', 'AR', 'VR', 'BSC', 'MSC', 'B.ED', 'D.ED', 'M.ED', 'BED', 'DR', 'BBS', 'BPO', 'HR', 'SC', 'ST'}


def ws(s):
    return re.sub(r'\s+', ' ', str(s or '')).strip(' ,.-')


def nice(s):
    """Turns SHOUTING names into normal ones and leaves mixed-case names alone."""
    s = ws(s)
    letters = [c for c in s if c.isalpha()]
    if not letters or sum(c.isupper() for c in letters) / len(letters) < .7:
        return s
    out = []
    for i, w in enumerate(s.split(' ')):
        core = w.strip('(),.&')
        if core.upper() in KEEP or re.fullmatch(r'(?:[A-Za-z]\.){1,5}[A-Za-z]?', w.strip('(),')) or (len(core) <= 4 and core.isalpha() and not re.search('[AEIOUY]', core.upper())):
            out.append(w.upper())
        elif i and core.lower() in SMALL:
            out.append(w.lower())
        else:
            out.append(re.sub(r"[A-Za-z][A-Za-z']*", lambda m: m[0][0].upper() + m[0][1:].lower(), w))
    return ' '.join(out)


def web(s):
    s = ws(s).lower()
    s = re.sub(r'^https?:/*', '', s).rstrip('/')
    s = re.sub(r'^www\.', '', s)
    return s if re.fullmatch(r'[a-z0-9-]+(\.[a-z0-9-]+)+(/[\w./~-]*)?', s) and s != 'na.na' and len(s) <= 80 else ''


def write(code, rows, unis=()):
    titles = sorted({t for r in rows for t in r['p']})
    at = {t: i for i, t in enumerate(titles)}
    ui = {u: i for i, u in enumerate(sorted({r['u'] for r in rows if r['u']}))}
    items = []
    for r in sorted(rows, key=lambda r: r['n'].lower()):
        p = [x for t in sorted(r['p']) for x in (at[t], r['p'][t])]
        it = [r['id'], r['n'], r['c'], r['t'], r['w'], r['y'], ui.get(r['u'], -1), p, r.get('a', '')]
        while it and it[-1] in ('', [], -1, 0):
            it.pop()
        items.append(it)
    (OUT / f'{code}.json').write_text(json.dumps({'c': titles, 'u': list(ui), 'i': items}, ensure_ascii=False, separators=(',', ':')), encoding='utf-8')
    return len(items), sum(bool(r['p']) for r in rows)


def us(db):
    con = duckdb.connect(db, read_only=True)
    q = lambda s: con.execute(s).fetchall()
    latest = q('select max(metadata_vintage) from ipeds_directory_info')[0][0]
    year = q('select max(year) from ipeds_completions_a')[0][0]
    bit = lambda a: 2 if a.startswith('Assoc') else 4 if a.startswith('Bachelor') else 8 if a.startswith('Master') else 16 if a.startswith('Doctor') else 32 if a.startswith('Post') else 1
    prog = collections.defaultdict(lambda: collections.defaultdict(int))
    for unit, title, lv in q(f"""select distinct a.unitid, c.cip_title::varchar, a.awlevel::varchar from ipeds_completions_a a
        join cip_info c on c.cip2020::varchar = a.cip2020::varchar where a.year = {year}"""):
        prog[unit][re.sub(r', General$', '', ws(title))] |= bit(lv)
    kind = {'Public': 'Public', 'Private not-for-profit': 'Private, nonprofit', 'Private for-profit': 'Private, for-profit'}
    by = collections.defaultdict(list)
    for r in q("""select unitid, institution_name, city_location_of_institution, state_abbreviation, control_of_institution, institutions_internet_website_address,
        institution_name_alias, institution_is_active_in_current_year, sector_of_institution, metadata_vintage from ipeds_directory_info"""):
        if r[8] == 'Administrative Unit' or not (r[0] in prog or (r[9] == latest and r[7] == 'Yes' and r[4] in kind)):
            continue
        alias = ws(r[6]) if isinstance(r[6], str) else ''
        by[r[3]].append(dict(id=str(r[0]), n=ws(r[1]), c=ws(r[2]), t=kind.get(r[4], ''), w=web(r[5]), y=0, u='', p=prog.get(r[0], {}), a=alias[:80]))
    return {f'US-{s}': write(f'US-{s}', rows) for s, rows in sorted(by.items())}, year


STATES = {'Andaman and Nicobar Islands': 'AN', 'Andhra Pradesh': 'AP', 'Arunachal Pradesh': 'AR', 'Assam': 'AS', 'Bihar': 'BR', 'Chandigarh': 'CH', 'Chhattisgarh': 'CG', 'Delhi': 'DL',
          'Goa': 'GA', 'Gujarat': 'GJ', 'Haryana': 'HR', 'Himachal Pradesh': 'HP', 'Jammu and Kashmir': 'JK', 'Jharkhand': 'JH', 'Karnataka': 'KA', 'Kerala': 'KL', 'Ladakh': 'LA',
          'Lakshadweep': 'LD', 'Madhya Pradesh': 'MP', 'Maharashtra': 'MH', 'Manipur': 'MN', 'Meghalaya': 'ML', 'Mizoram': 'MZ', 'Nagaland': 'NL', 'Odisha': 'OD', 'Puducherry': 'PY',
          'Punjab': 'PB', 'Rajasthan': 'RJ', 'Sikkim': 'SK', 'Tamil Nadu': 'TN', 'Telangana': 'TS', 'The Dadra and Nagar Haveli and Daman and Diu': 'DH', 'Dadra and Nagar Haveli': 'DH',
          'Daman and Diu': 'DH', 'Tripura': 'TR', 'Uttar Pradesh': 'UP', 'Uttarakhand': 'UK', 'West Bengal': 'WB'}
SHORT = {'govt': 'government', 'engg': 'engineering', 'engineerin': 'engineering', 'tech': 'technology', 'inst': 'institute', 'mgmt': 'management', 'univ': 'university', 'coll': 'college',
         'poly': 'polytechnic', 'mahavidhyalaya': 'mahavidyalaya', 'mahavidhalaya': 'mahavidyalaya', 'st': 'saint', 'smt': '', 'shri': '', 'shree': '', 'sri': '', 'dr': ''}

KINDS = set('women men girls boys campus centre center school polytechnic engineering management pharmacy nursing education law arts science commerce studies technology research university college institute institution evening morning second shift unit ii iii iv 1 2 3 computer applications business diploma degree pg ug autonomous off'.split())


def key(s):
    s = re.sub(r'\([^)]*\)', ' ', s.lower()).replace('&', ' ')
    s = re.sub(r'\b([a-z])\.(?=[a-z]\b)', r'\1', s)
    t = [SHORT.get(w, w) for w in re.findall(r'[a-z0-9]+', s)]
    return ' '.join(w for w in t if w and w not in SMALL)


def course(s):
    s = ws(s).upper().replace('&', ' AND ')
    s = re.sub(r'\bENGG\b\.?', 'ENGINEERING', s)
    s = re.sub(r'\s*\(\s*', ' (', s).replace(' )', ')')
    s = re.sub(r'\s+', ' ', s)
    s = {'MASTERS IN COMPUTER APPLICATIONS': 'MCA', 'MASTER OF COMPUTER APPLICATIONS': 'MCA', 'MASTERS IN BUSINESS ADMINISTRATION': 'MBA', 'MASTER OF BUSINESS ADMINISTRATION': 'MBA'}.get(s, s)
    s = s.replace('ELECTRONICS AND COMMUNICATIONS ENGINEERING', 'ELECTRONICS AND COMMUNICATION ENGINEERING').replace('ARTIFICIAL INTELLIGENCE (AI)', 'ARTIFICIAL INTELLIGENCE')
    return nice(s)[:110]


def india(folder, aicte):
    by = collections.defaultdict(list)
    for f in ('university', 'college', 'standalone'):
        rows = list(openpyxl.load_workbook(f'{folder}/{f}.xlsx', read_only=True).worksheets[0].iter_rows(values_only=True))
        head = next(i for i, r in enumerate(rows) if r and r[0] == 'Aishe Code')
        col = {h: i for i, h in enumerate(rows[head]) if h}
        for r in rows[head + 1:]:
            if not r[0] or not ws(r[1]):
                continue
            g = lambda h: '' if h not in col or ws(r[col[h]]) in ('', '-') else ws(r[col[h]])
            y = g('Year Of Establishment')
            t = 'University' if f == 'university' else g('College Type') or 'College' if f == 'college' else g('Standalone Type') or 'Institute'
            by[STATES[r[2].strip()]].append(dict(id=ws(r[0]), n=nice(r[1])[:140], c=nice(r[3]), t=t, w=web(g('Website')), y=int(y) if re.fullmatch(r'1[5-9]\d\d|20[0-2]\d', y) else 0,
                                                  u=nice(g('University Name'))[:120] if f == 'college' else '', p={}))
    lvl = {'DIPLOMA': 1, 'POST DIPLOMA': 1, 'UNDER GRADUATE': 4, 'UG': 4, 'BACHELOR OF VOCATION (B. VOC)': 4, 'Integrated': 4, 'DualDegree': 4, 'POST GRADUATE': 8, 'FELLOWSHIP': 32}
    idx = {s: collections.defaultdict(list) for s in by}
    for s, rows in by.items():
        for r in rows:
            r['k'] = key(r['n'])
            idx[s][' '.join(sorted(r['k'].split()))].append(r)
    dist = {s: collections.defaultdict(list) for s in by}
    for s, rows in by.items():
        for r in rows:
            dist[s][r['c'].lower()].append(r)
    stat = collections.Counter()
    for x in json.load(open(aicte, encoding='utf-8')):
        s, k, d = STATES[x['state']], key(x['institute_name']), ws(x['district']).lower()
        hit = idx[s].get(' '.join(sorted(k.split())), [])
        same = [r for r in hit if r['c'].lower() == d]
        r = same[0] if same else hit[0] if len(hit) == 1 and len(k.split()) >= 4 else None   # a common name in another district is not a match
        if not r and d in dist[s]:
            near = [(difflib.SequenceMatcher(None, k, c['k']).ratio(), i) for i, c in enumerate(dist[s][d]) if abs(len(c['k']) - len(k)) <= max(4, len(k) * .15)]
            best = max(near, default=(0, 0))
            if best[0] >= .93:
                r = dist[s][d][best[1]]
        if not r and len(k.split()) >= 3:
            # AISHE often adds the town: "Manipal Institute of Technology, Manipal". Same district, and the extra words must not change what the place is.
            ks = k.split()
            ext = [c for c in dist[s].get(d, []) if (a := c['k'].split())[:min(len(a), len(ks))] == ks[:min(len(a), len(ks))] and min(len(a), len(ks)) >= 3
                   and 0 < abs(len(a) - len(ks)) <= 2 and not set(a[len(ks):] + ks[len(a):]) & KINDS]
            if len(ext) == 1:
                r = ext[0]
        stat['joined' if r else 'added'] += 1
        if not r:
            u = nice(x.get('university'))
            r = dict(id='T' + x['aicte_id'].split('-')[-1], n=nice(x['institute_name'])[:140], c=nice(x['district']), t='Technical institute', w='', y=0,
                     u='' if u.lower() in ('', 'none', 'not applicable') else u[:120], p={})
            by[s].append(r)
        for p in x['programmes']:
            t = course(p['course'])
            if t:
                r['p'][t] = r['p'].get(t, 0) | lvl.get(p['level'], 32)
    print(stat)
    return {f'IN-{s}': write(f'IN-{s}', rows) for s, rows in sorted(by.items())}


u, year = us(sys.argv[1])
n = india(sys.argv[2], sys.argv[3])
for name, d in (('US', u), ('IN', n)):
    print(name, 'institutions', sum(v[0] for v in d.values()), 'with programs', sum(v[1] for v in d.values()), 'files', len(d))
print('IPEDS year', year)
print(json.dumps({k: v[0] for k, v in {**u, **n}.items()}))
