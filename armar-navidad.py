#!/usr/bin/env python3
"""Genera navidad.html (francapastas.com/navidad) a partir de index.html.
Es la misma página, pero muestra solo los especiales de Navidad y Año Nuevo.
Correr SIEMPRE después de tocar index.html:  python3 armar-navidad.py"""
import re
s = open('index.html', encoding='utf-8').read()
T = 'Especiales de Navidad y Año Nuevo · Franca Pastas'
D = 'Pastas, pollo arrollado, vitel toné, tartas y más para tu mesa de fiestas. Pedí por encargue online, hechos a mano en General Pico, La Pampa.'
s = s.replace('<title>Franca Pastas · Pastas hechas a mano</title>', '<title>%s</title>' % T, 1)
s = re.sub(r'(<meta name="description" content=")[^"]*"', r'\g<1>%s"' % D, s, count=1)
s = re.sub(r'(<meta property="og:title" content=")[^"]*"', r'\g<1>%s"' % T, s, count=1)
s = re.sub(r'(<meta property="og:description" content=")[^"]*"', r'\g<1>%s"' % D, s, count=1)
s = s.replace('<meta property="og:url" content="https://francapastas.com/">', '<meta property="og:url" content="https://francapastas.com/navidad">', 1)
s = s.replace('<meta property="og:image" content="https://francapastas.com/images/og.jpg">', '<meta property="og:image" content="https://francapastas.com/images/og-navidad.jpg">', 1)
s = re.sub(r'(<meta name="twitter:title" content=")[^"]*"', r'\g<1>%s"' % T, s, count=1)
s = re.sub(r'(<meta name="twitter:description" content=")[^"]*"', r'\g<1>%s"' % D, s, count=1)
s = s.replace('<meta name="twitter:image" content="https://francapastas.com/images/og.jpg">', '<meta name="twitter:image" content="https://francapastas.com/images/og-navidad.jpg">', 1)
s = s.replace('<link rel="canonical" href="https://francapastas.com/">', '<link rel="canonical" href="https://francapastas.com/navidad">', 1)
assert s.count('</head><body>') == 1
s = s.replace('</head><body>', '</head><body data-only="navidad">', 1)
open('navidad.html', 'w', encoding='utf-8').write(s)
print('navidad.html listo')
