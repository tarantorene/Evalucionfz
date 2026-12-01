# Evaluación del Personal — FUNDAMETZ S.A.

Aplicación web para la **Evaluación del Personal (formato GCA-FOR-011 v6)**: evaluación anual y de fin de periodo de prueba (90 días), con calificación por Recursos Humanos y por cada jefatura, conectada a **Supabase**.

- Una sola página (`index.html`), sin compilación: se publica tal cual en GitHub Pages, Netlify o un servidor interno.
- Base de datos en Supabase con tablas protegidas: todo pasa por funciones que validan usuario, clave y rol.
- Funciona en computadora, tablet y celular.

## Estructura

```
index.html                 La aplicación
config.js                  URL y clave pública de Supabase (lo único que se edita)
supabase/schema.sql        Tablas, seguridad y funciones (ejecutar en Supabase)
herramientas/              Script para convertir el Excel GCA-FOR-011 en SQL de carga
```

> **Datos personales:** el Excel, el SQL con los datos del personal y las claves de las jefaturas **no van en este repositorio** (ver `.gitignore`). Se cargan directamente en Supabase.

## Instalación

### 1. Base de datos (Supabase)
1. Entre a su proyecto en [supabase.com](https://supabase.com) → **SQL Editor** → **New query**.
2. Pegue el contenido de `supabase/schema.sql` y presione **Run**. Se puede volver a ejecutar cuando haya actualizaciones; no borra datos.
3. En otra consulta pegue `datos_2025.sql` (archivo entregado aparte, no está en GitHub) y presione **Run**, **una sola vez**.

Todas las tablas empiezan con `ev_`, así que puede usar el mismo proyecto de otras aplicaciones sin conflicto.

### 2. Configuración
En Supabase → **Project Settings → API** copie *Project URL* y la clave *anon public* en `config.js`:

```js
window.EV_CONFIG = {
  SUPABASE_URL: 'https://xxxxxxxx.supabase.co',
  SUPABASE_ANON_KEY: 'eyJhbGciOi...',
  REFRESCO_SEG: 15
};
```

Nunca use la clave `service_role` en este archivo.

### 3. Publicar
**GitHub Pages:** repositorio → **Settings → Pages** → *Source: Deploy from a branch* → rama `main`, carpeta `/ (root)` → **Save**. En un par de minutos queda en `https://SU-USUARIO.github.io/evaluacion-personal-fundametz/`.

> GitHub Pages gratis requiere repositorio **público**. El código no contiene datos ni secretos, pero si prefiere repositorio **privado**, publíquelo gratis con Netlify o Vercel conectando el repositorio.

### 4. Primer ingreso
Usuario **admin**, clave **Fundametz2026\*** → el sistema obliga a cambiarla. Luego, en **Mantenimiento**, revise áreas, cargos y jefaturas, y entregue a cada jefatura su usuario y clave temporal.

## Roles

| Rol | Qué hace |
|---|---|
| **ADMIN** | Todo lo de RRHH + mantenimiento (áreas, cargos, usuarios y claves), parámetros, auditoría, reabrir y eliminar evaluaciones. |
| **RRHH** | Califica **Educación, Formación y Experiencia**; crea y cierra evaluaciones; imprime el formato; trabajadores y reportes. |
| **JEFATURA** | Solo ve a su personal y es la **única** que califica **Habilidades**. Pantalla simplificada. |

## Cómo se trabaja

1. **Por evaluar** (pantalla de inicio): cada usuario ve sus pendientes por área y el botón **Empezar a evaluar**, que abre una evaluación tras otra.
2. RRHH crea con un clic las evaluaciones **anuales** (último trimestre) y las de **periodo de prueba** (al cumplir 90 días); el sistema avisa quién falta.
3. RRHH y la jefatura califican su parte en pantalla completa, con la **calificación anterior** como guía y el total en tiempo real.
4. Completas las dos partes, RRHH **cierra** e **imprime** el formato GCA-FOR-011 para firmas.
5. En el primer trimestre del año siguiente se registra el **seguimiento de eficacia** de la capacitación obligatoria.

**Regla:** total menor al umbral (75 administrativo / 50 operativo) = capacitación **obligatoria**; igual o mayor = opcional. Los umbrales se cambian en *Mantenimiento → Parámetros*.

## Seguridad

- Tablas con RLS y sin acceso directo; solo funciones `ev_*` con validación de sesión y rol.
- Claves cifradas (bcrypt), bloqueo de 15 minutos tras 5 intentos fallidos, sesión de 10 horas, cambio obligatorio de la clave temporal.
- Registro de auditoría de todas las acciones.
- Datos personales fuera del repositorio, en cumplimiento de la LOPDP.

## Importar datos desde Excel

```bash
pip install openpyxl
python herramientas/generar_datos_2025.py EVALUACION.xlsx datos_2025.sql claves_jefaturas.csv
```

Genera el SQL de carga y las claves temporales de las jefaturas. Ambos archivos son confidenciales y están excluidos de Git.
