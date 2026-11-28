# -*- coding: utf-8 -*-
"""Figura del modelo entidad-relación de la verificación anti-IA de la evidencia.

Muestra fotos_trabajo con las columnas de la migración
20261128210000_evidencia_sospechosa_ia.sql y las tablas que toca el flujo
(alertas, procedencia, notificaciones, pagos, auditoría). Mismo estilo que
gen_er_extra_a12_a14.py. Requiere Graphviz (dot).
"""
import subprocess
from pathlib import Path

OUT = Path(__file__).resolve().parent / "figuras"
OUT.mkdir(exist_ok=True)
FONT = "DejaVu Sans"
COLOR, BG = "#7A4E3A", "#F3EBE6"
NUEVO = "#FFF1C2"  # columnas nuevas (28-nov-2026)


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;")


def nodo(nombre, cols):
    rows = [
        f'<tr><td colspan="3" bgcolor="{COLOR}" align="left">'
        f'<font color="white" point-size="11"><b>{esc(nombre)}</b></font></td></tr>'
    ]
    for tag, col, ty in cols:
        nuevo = "N" in tag
        tag = tag.replace("N", "").strip()
        name = f"<b><u>{esc(col)}</u></b>" if "PK" in tag else (f"<i>{esc(col)}</i>" if "FK" in tag else esc(col))
        cbg = NUEVO if nuevo else (BG if tag else "white")
        rows.append(
            "<tr>"
            f'<td align="left" bgcolor="{cbg}"><font point-size="9" color="#555555">{esc(tag or " ")}</font></td>'
            f'<td align="left" bgcolor="{cbg}"><font point-size="10">{name}</font></td>'
            f'<td align="left" bgcolor="{cbg}"><font point-size="9" color="#444444">{esc(ty)}</font></td>'
            "</tr>"
        )
    return (
        f'"{nombre}" [label=<<table border="1" cellborder="0" cellspacing="0" cellpadding="1" color="{COLOR}">'
        + "".join(rows)
        + "</table>>];"
    )


def externo(nombre, cols):
    filas = "".join(
        f'<tr><td align="left"><font point-size="9" color="#555555">{esc(c)}</font></td></tr>' for c in cols
    )
    return (
        f'"{nombre}" [label=<<table border="1" cellborder="0" cellspacing="0" cellpadding="2" color="#7F7F7F" style="dashed">'
        f'<tr><td bgcolor="#EFEFEF"><font point-size="10" color="#333333"><b>{esc(nombre)}</b></font></td></tr>'
        f"{filas}</table>>];"
    )


FOTOS = [
    ("PK", "id", "text"),
    ("FK", "id_trabajo", "text"),
    ("", "ruta_foto", "text"),
    ("", "tipo_medio", "text"),
    ("", "origen_captura", "text (camara_app | galeria)"),
    ("", "hash_sha256 · hash_original", "text"),
    ("", "hash_perceptual", "text (dHash)"),
    ("", "latitud · longitud · distancia_metros", "float8 · numeric"),
    ("", "metadata_original", "jsonb (EXIF, XMP, C2PA)"),
    ("", "confianza", "confiable | no_verificada | sospechosa"),
    ("N", "motivos_confianza", "text[]"),
    ("N", "revision", "aceptada | rechazada"),
    ("N", "nota_revision", "text"),
    ("N FK", "revisada_por", "uuid → perfiles"),
    ("N", "revisada_en", "timestamptz"),
    ("N", "ia_resultado", "artificial | real | sin_configurar | error | no_aplica"),
    ("N", "ia_puntaje", "numeric (0 a 1)"),
    ("N", "ia_modelo · ia_analizada_en", "text · timestamptz"),
]
ALERTAS = [
    ("PK", "id", "uuid"),
    ("", "tipo", "evidencia_ia | evidencia_sospechosa | evidencia_duplicada"),
    ("FK", "id_foto", "text"),
    ("FK", "id_trabajo", "text"),
    ("", "detalle", "text"),
    ("", "creado_en", "timestamptz"),
]
PROC = [
    ("PK", "id", "uuid"),
    ("FK", "id_foto", "text"),
    ("", "confianza", "text"),
    ("", "motivo", "text (origen:motivos)"),
    ("", "hashes · distancia · nonce", "text · numeric"),
]

lines = [
    "digraph x {",
    f'graph [fontname="{FONT}", bgcolor="white", pad="0.1", nodesep="0.45", ranksep="0.6", splines="spline", rankdir="LR"];',
    f'node [shape=plaintext, fontname="{FONT}"];',
    f'edge [fontname="{FONT}", color="{COLOR}", penwidth="1.3", arrowsize="0.8", dir="both"];',
    nodo("fotos_trabajo", FOTOS),
    nodo("alertas_evidencia", ALERTAS),
    nodo("evidencia_procedencia", PROC),
    externo("trabajos", ["id (PK)", "estado", "latitud · longitud"]),
    externo("pagos", ["id (PK)", "id_trabajo (FK)", "estado: retenido → liberado", "trigger pagos_retener_por_evidencia"]),
    externo("notificaciones", ["id_usuario (FK)", "titulo «Evidencia con posible IA…»"]),
    externo("auditoria_consola", ["accion = revisar_evidencia", "motivo"]),
    externo("perfiles", ["id (PK)", "rol = administrador"]),
    externo("app_config", ["soporte_ventana_galeria_horas = 24", "soporte_umbral_detector_ia = 0,8", "soporte_radio_evidencia_m = 500"]),
]


def rel(a, b, lab):
    lines.append(
        f'"{a}" -> "{b}" [arrowtail="crowodot", arrowhead="teetee", label=<<font point-size="9" color="#555555">{esc(lab)}</font>>];'
    )


rel("fotos_trabajo", "trabajos", "id_trabajo")
rel("pagos", "trabajos", "id_trabajo")
rel("alertas_evidencia", "fotos_trabajo", "id_foto")
rel("evidencia_procedencia", "fotos_trabajo", "id_foto")
rel("fotos_trabajo", "perfiles", "revisada_por")
lines.append('"notificaciones" -> "perfiles" [arrowtail="crowodot", arrowhead="teetee", label=<<font point-size="9" color="#555555">id_usuario</font>>];')
lines.append('{ rank=same; "alertas_evidencia" "evidencia_procedencia" }')
lines.append('{ rank=same; "trabajos" "perfiles" }')
lines.append('{ rank=same; "pagos" "notificaciones" "auditoria_consola" "app_config" }')
lines.append('"auditoria_consola" -> "app_config" [style="invis", dir="none"];')
lines.append("}")
dot = "\n".join(lines)
name = "er80_15_evidencia_anti_ia"
(OUT / f"{name}.dot").write_text(dot, encoding="utf-8")
subprocess.run(["dot", "-Tsvg", "-o", str(OUT / f"{name}.svg")], input=dot, text=True, check=True)
subprocess.run(["dot", "-Tpng", "-Gdpi=200", "-o", str(OUT / f"{name}.png")], input=dot, text=True, check=True)
print("wrote", name)
