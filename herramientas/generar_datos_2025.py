"""Genera el SQL de carga a partir del Excel GCA-FOR-011 (hojas UNICO y Hoja2).

Uso:  python generar_datos_2025.py EVALUACION.xlsx datos_2025.sql claves_jefaturas.csv

Los archivos generados contienen datos personales y claves: están excluidos por
.gitignore y NO deben subirse a GitHub. Ejecute el .sql en Supabase > SQL Editor.
"""
import sys, json, secrets, unicodedata, datetime, csv
import openpyxl

SRC, OUT_SQL, OUT_CSV = sys.argv[1], sys.argv[2], sys.argv[3]
wb = openpyxl.load_workbook(SRC, data_only=True)

def ced(c): return str(c).strip().replace('\t', '').replace(' ', '').zfill(10)
def q(s): return 'null' if s is None or s == '' else "'" + str(s).replace("'", "''") + "'"
def num(v):
    if v in (None, '', 'N/A', '#N/A'): return None
    try: return round(float(v), 4)
    except Exception: return None
def d(v): return v.date() if isinstance(v, datetime.datetime) else v
def sin_tildes(s): return ''.join(c for c in unicodedata.normalize('NFD', s) if unicodedata.category(c) != 'Mn')

rows = [r[:27] for r in wb['UNICO'].iter_rows(min_row=6, values_only=True) if r[1] or r[2]]
h2 = [r for r in wb['Hoja2'].iter_rows(min_row=2, values_only=True) if r[0]]

# ---------- Jefaturas ----------
evaluadores = []
for r in rows:
    for n in str(r[5]).split('/'):
        n = n.strip()
        if n and n not in evaluadores: evaluadores.append(n)
usuarios, creds = {}, []
for n in evaluadores:
    limpio = sin_tildes(n.replace('ING.', '').strip()).upper().replace('Ñ', 'N')
    p = limpio.split()
    us = (p[0][0] + p[-1]).lower()
    while us in [u['usuario'] for u in usuarios.values()]: us += '2'
    clave = 'Fz' + ''.join(secrets.choice('abcdefghjkmnpqrstuvwxyz') for _ in range(4)) + ''.join(secrets.choice('23456789') for _ in range(4))
    usuarios[n] = {'usuario': us, 'nombre': n.replace('ING. ', ''), 'clave': clave}
    creds.append([n.replace('ING. ', ''), us, clave])

# ---------- Trabajadores ----------
trab = {}
for r in h2:
    c = ced(r[0])
    trab[c] = dict(cedula=c, nombres=f'{r[1].strip()} {r[2].strip()}', genero=r[3], area=r[4],
                   activo=(r[5] == 'ACTIVO'), fecha_ingreso=d(r[6]), cargo=None, perfil='OPERATIVO', jefe=None, edu=None)

def perfil_de(r):
    # El perfil se deduce de la escala usada en el Excel: "Manejo de sistemas de gestión" = N/A solo en operativos
    if r[16] == 'N/A': return 'OPERATIVO'
    if num(r[16]) is not None: return 'ADMINISTRATIVO'
    if r[9] == 'N/A': return 'OPERATIVO'
    if r[12] == 'N/A': return 'ADMINISTRATIVO'
    return 'ADMINISTRATIVO' if r[26] == 'ADMINISTRACION' else 'OPERATIVO'

EDU = ['POSTGRADO', 'PREGRADO', 'BACHILLERATO', 'BASICO']
EXP = ['MAS5', 'DE2A5', 'MENOS2', 'DIFERENTE']
evals, avisos = [], []
for r in rows:
    c = ced(r[1]); perf = perfil_de(r)
    edu_i = [i for i in range(4) if (num(r[9 + i]) or 0) > 0]
    exp_i = [i for i in range(4) if (num(r[21 + i]) or 0) > 0]
    t = trab.setdefault(c, dict(cedula=c, nombres=r[2].strip(), genero=None, area=r[4], activo=True,
                               fecha_ingreso=d(r[6]), cargo=None, perfil=perf, jefe=None, edu=None))
    t.update(nombres=r[2].strip(), area=r[4], cargo=str(r[3]).strip(), perfil=perf,
             jefe=str(r[5]).split('/')[0].strip(), fecha_ingreso=t['fecha_ingreso'] or d(r[6]))
    if edu_i: t['edu'] = EDU[edu_i[0]]
    fecha = d(r[8]); fi = d(r[6])
    if fi and fecha < fi:
        corr = fecha.replace(year=fecha.year + 1)
        avisos.append(f'{r[2]}: fecha de evaluación {fecha} anterior al ingreso {fi}; se corrigió a {corr}')
        fecha = corr
    tipo = 'PERIODO_PRUEBA' if fi and (fecha - fi).days <= 150 else 'ANUAL'
    form = {f'f{i+1}': num(r[13 + i]) for i in range(4)}
    hab = {f'h{i+1}': num(r[17 + i]) for i in range(4)}
    faltan = any(v == '#N/A' for v in r[13:21])
    rr = dict(edu_opcion=EDU[edu_i[0]] if edu_i else None, edu_puntaje=num(r[9 + edu_i[0]]) if edu_i else None,
              form=form, exp_opcion=EXP[exp_i[0]] if exp_i else None, observaciones=None)
    if faltan:
        avisos.append(f'{r[2]}: sin calificación de Formación/Habilidades en el Excel (#N/A) — queda pendiente')
    evals.append(dict(cedula=c, tipo=tipo, fecha=fecha, perfil=perf, area=r[4], cargo=str(r[3]).strip(),
                      evaluador=str(r[5]).strip(), jefe=str(r[5]).split('/')[0].strip(),
                      rrhh=rr, hab=hab, completa=not faltan, total_excel=num(r[25])))

# ---------- SQL ----------
L = ['-- Datos 2025 importados desde ESTE_GCA-FOR-011_EVALUACION_DE_PERSONAL_15-12-2025_ULTIMO.xlsx',
     '-- Ejecutar DESPUÉS de schema.sql. Se puede ejecutar una sola vez (evita duplicados).',
     'begin;']
areas = sorted({t['area'] for t in trab.values() if t['area']} )
for a in areas: L.append(f"insert into ev_areas(nombre) values ({q(a.strip().upper())}) on conflict (nombre) do nothing;")
cargos = {}
for e in evals: cargos.setdefault(e['cargo'].upper(), e['perfil'])
for cg, pf in sorted(cargos.items()):
    L.append(f"insert into ev_cargos(nombre, perfil) values ({q(cg)}, {q(pf)}) on conflict (nombre) do nothing;")
for n, u in usuarios.items():
    L.append(f"insert into ev_usuarios(usuario, nombre, rol, clave_hash, debe_cambiar) values ({q(u['usuario'])}, {q(u['nombre'])}, 'JEFATURA', "
             f"extensions.crypt({q(u['clave'])}, extensions.gen_salt('bf')), true) on conflict (usuario) do nothing;")
for t in trab.values():
    jefe = usuarios.get(t['jefe'], {}).get('usuario') if t['jefe'] else None
    L.append(
        "insert into ev_trabajadores(cedula, nombres, genero, area_id, cargo_id, jefatura_id, perfil, fecha_ingreso, fecha_ingreso_cargo, nivel_educacion, activo) values ("
        f"{q(t['cedula'])}, {q(t['nombres'].upper())}, {q(t['genero'])}, "
        f"(select id from ev_areas where nombre = {q((t['area'] or '').strip().upper())}), "
        f"(select id from ev_cargos where nombre = {q((t['cargo'] or '').upper())}), "
        f"(select id from ev_usuarios where usuario = {q(jefe)}), {q(t['perfil'])}, {q(t['fecha_ingreso'])}, {q(t['fecha_ingreso'])}, "
        f"{q(t['edu'])}, {'true' if t['activo'] else 'false'}) on conflict (cedula) do nothing;")
for e in evals:
    jefe = usuarios[e['jefe']]['usuario']
    ok = 'true' if e['completa'] else 'false'
    hab = {k: v for k, v in e['hab'].items()} if e['completa'] else {}
    L.append(
        "insert into ev_evaluaciones(trabajador_id, tipo, anio, fecha, perfil, area_id, cargo_id, jefatura_id, evaluador_nombre, "
        "meses_cargo, meses_empresa, rrhh, jefe, rrhh_ok, jefe_ok, cerrada, cerrada_fecha, origen) "
        f"select t.id, {q(e['tipo'])}, {e['fecha'].year}, {q(e['fecha'])}, {q(e['perfil'])}, t.area_id, t.cargo_id, "
        f"(select id from ev_usuarios where usuario = {q(jefe)}), {q(e['evaluador'])}, "
        f"_ev_meses(t.fecha_ingreso, {q(e['fecha'])}::date), _ev_meses(t.fecha_ingreso, {q(e['fecha'])}::date), "
        f"{q(json.dumps(e['rrhh']))}::jsonb, {q(json.dumps({'hab': hab, 'observaciones': None}))}::jsonb, "
        f"{ok}, {ok}, {ok}, case when {ok} then now() end, 'EXCEL_2025' "
        f"from ev_trabajadores t where t.cedula = {q(e['cedula'])} on conflict do nothing;")
L.append("select _ev_recalc(id) from ev_evaluaciones where origen = 'EXCEL_2025';")
# Evaluaciones cuyo puntaje en Excel no cuadra con la escala del perfil: quedan abiertas para revisión
for e in evals:
    if e['completa'] and e['total_excel'] is not None:
        L.append(
            "update ev_evaluaciones e set cerrada = false, cerrada_fecha = null, rrhh = e.rrhh || jsonb_build_object('observaciones', "
            f"'REVISAR: en el Excel 2025 el total fue {round(e['total_excel'],2)}; algunos puntajes superan el máximo del perfil ' || e.perfil || ' y el sistema los limitó.') "
            f"from ev_trabajadores t where t.id = e.trabajador_id and t.cedula = {q(e['cedula'])} and e.tipo = {q(e['tipo'])} "
            f"and e.origen = 'EXCEL_2025' and abs(e.total - {e['total_excel']}) > 0.01;")
L.append("insert into ev_auditoria(usuario, accion, detalle) values ('sistema', 'IMPORTAR_EXCEL_2025', "
         f"jsonb_build_object('evaluaciones', {len(evals)}, 'trabajadores', {len(trab)}));")
L.append('commit;')
open(OUT_SQL, 'w', encoding='utf-8').write('\n'.join(L) + '\n')

with open(OUT_CSV, 'w', newline='', encoding='utf-8-sig') as f:
    w = csv.writer(f, delimiter=';'); w.writerow(['JEFATURA', 'USUARIO', 'CLAVE TEMPORAL']); w.writerows(creds)
json.dump({'avisos': avisos, 'totales': {e['cedula'] + e['tipo']: e['total_excel'] for e in evals},
           'n_trab': len(trab), 'n_eval': len(evals), 'n_jefes': len(usuarios)},
          open(OUT_SQL + '.check.json', 'w'), default=str, ensure_ascii=False, indent=1)
print(len(trab), 'trabajadores', len(evals), 'evaluaciones', len(usuarios), 'jefaturas')
print('\n'.join(avisos))
