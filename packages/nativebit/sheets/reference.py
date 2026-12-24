"""Regenerate with Python, openpyxl and soffice in a temporary directory.

    python3 reference.py > reference_wbtest.mbt

CI reads the committed table and needs none of those tools.
"""
import datetime
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

import openpyxl
from openpyxl.utils.datetime import to_excel

DATA = [
    ["Amount", "Price", "Code", "Value"],
    [3, 10, "A", 1],
    [7, 20, "B", 2],
    [None, 30, "C", 3],
    ["=1/0", 40, "D", 4],
    [True, 50, "E", 5],
    [10, 60, "F", 6],
    ["7", 70, "G", 7],
]

# Vary one argument at a time. Keep the formula itself outside every data range.
ARGS = ['2', '"X"', '"2"', 'A4', 'TRUE', 'A5', 'A2', 'A1:B3', 'A2:D2', 'A1:A7', '']
SPECS = [
    'SUM({},1)', 'AVERAGE({},1)', 'MIN({},1)', 'MAX({},1)', 'COUNT({},1)',
    'COUNTA({},1)', 'AND({},TRUE)', 'OR({},FALSE)', 'COUNTIF(A1:A7,">5")',
    'SUMIF(A1:A7,">5",B2:B4)', 'ROUND(1.005,2)', 'ABS(2)', 'MOD(7,3)',
    'POWER(2,3)', 'SQRT(4)', 'IF(TRUE,"yes","no")', 'NOT(FALSE)', 'IFERROR(1/0,5)',
    'LEN("AB")', 'LEFT("hello",3)', 'RIGHT("hello",3)', 'MID("hello",2,3)',
    'TRIM("  a  b ")', 'UPPER("hello")', 'LOWER("HELLO")', 'FIND("B","ABC",1)',
    'SUBSTITUTE("first second","s","S",2)', 'TEXT(42.55,"0.00")', 'VALUE("123")',
    'DATE(2020,2,29)', 'YEAR(45000)', 'MONTH(45000)', 'DAY(45000)',
    'VLOOKUP(20,B2:D7,2,FALSE)', 'INDEX(A2:D4,2,3)', 'MATCH(20,B2:B7,0)',
]
EXTRA = [
    'TODAY()-TODAY()', 'COUNTIF(A1:A4,">5")', 'COUNTIF(A1:A4,"<5")', 'COUNTIF(A1:A4,0)',
    'COUNTIF(A1:A4,"7")', 'SUMIF(A1:A7,">5")', 'VLOOKUP(10,A1:A7,1,FALSE)',
    'SUM(A1,A2,A3)', 'AVERAGE(A1,A2)', 'MAX(A1,A2)', 'SUM(A6,1)', 'INDEX(A1:D1,3)',
    'MATCH(5,B2:B7,-1)', 'TEXT(45000,"mm/dd")', 'TEXT(45000,"yy-mm")',
    'TEXT(5,"$0.00")', 'Z9', '0.1+0.2=0.3', 'TRUE=1', '7>TRUE', '1+2*4',
    'A1&" / "&A2', '2^3', '1/0', 'A2<>A3', '"HELLO"="hello"', 'A2-A3',
    'IFERROR(A5,3)', 'IF(FALSE,1/0,4)', 'ROUND(-1.005,2)', 'SUMIF(A2:A7,">5",B2)',
    'COUNTIF(A1:A7,"")', 'COUNTIF(A1:A7,"<>")', 'COUNTIF(A1:A7,">0")',
    'COUNTIF(A1:A7,TRUE)', 'COUNTIF(A1:A7,"Amount")', 'COUNTIF(A1:A7,"<>5")',
    'MATCH("B",C2:C7,0)', 'MATCH(22,B2:B7,1)', 'INDEX(A1:D1,MATCH("Code",A1:D1,0))',
    'INDEX(A2:D2,2)', 'SUM(B2:B4)', 'AVERAGE(B2:B4)', 'LEN("")', 'SUM(A5,1)',
    'XLOOKUP(20,B2:B7,C2:C7)', 'XLOOKUP(90,B2:B7,C2:C7,"none")',
    'XLOOKUP("Code",A1:D1,A2:D2)', 'XLOOKUP(A7,A1:A7,B1:B7)',
]
# Only explicit Excel differences go here, never the result of the implementation.
EXCEL = {
    **{f'{f}("2",1)': (v, 'Excel coerces numeric literals passed directly')
       for f, v in zip(['SUM', 'AVERAGE', 'MIN', 'MAX'], ['3', '1.5', '1', '2'])},
    'COUNT(A1:A7,1)': ('4', 'Excel excludes booleans in a reference'),
    'SUM(A6,1)': ('1', 'Excel excludes booleans in a reference'),
    'SUMIF(A1:A7,">5",A4)': ('0', 'Excel excludes booleans in the sum range'),
    'COUNTIF(A1:A7,">0")': ('3', 'Excel numeric comparison excludes TRUE'),
    'TRUE=1': ('FALSE', 'Excel ranks booleans above numbers'),
    '7>TRUE': ('FALSE', 'Excel ranks booleans above numbers'),
    **{f: (v, 'Excel converts logical TRUE to four letters')
       for f, v in [
           ('LEN(TRUE)', '4'), ('LEFT(TRUE,3)', 'TRU'), ('RIGHT(TRUE,3)', 'RUE'),
           ('MID(TRUE,2,3)', 'RUE'), ('TRIM(TRUE)', 'TRUE'), ('UPPER(TRUE)', 'TRUE'),
           ('LOWER(TRUE)', 'true'), ('SUBSTITUTE(TRUE,"s","S",2)', 'TRUE'),
           ('SUBSTITUTE("first second","s",TRUE,2)', 'first TRUEecond')]},
    **{f'DATE({arg},2,29)': (v, 'Excel adds 1900 to a year below 1900 and includes serial 60')
       for arg, v in zip(['2', '"2"', 'A4', 'TRUE', 'A2'], ['791', '791', '60', '426', '1156'])},
    **{f'{f}({arg})': (v, 'Excel serial 1 is Jan 1 1900, serial 0 is Jan 0')
       for f, arg, v in [
           ('YEAR', 'A4', '1900'), ('YEAR', 'TRUE', '1900'),
           ('MONTH', 'A4', '1'), ('MONTH', 'TRUE', '1'),
           ('DAY', '2', '2'), ('DAY', '"2"', '2'), ('DAY', 'A4', '0'),
           ('DAY', 'TRUE', '1'), ('DAY', 'A2', '3')]},
    'XLOOKUP(20,B2:B7,C2:C7)': ('B', 'Calc 24.2 has no XLOOKUP, exact row 3'),
    'XLOOKUP(90,B2:B7,C2:C7,"none")': ('none', 'Calc 24.2 has no XLOOKUP, fallback'),
    'XLOOKUP("Code",A1:D1,A2:D2)': ('A', 'Calc 24.2 has no XLOOKUP, horizontal'),
    'XLOOKUP(A7,A1:A7,B1:B7)': ('60', 'Calc 24.2 has no XLOOKUP, skip error in A5'),
}


# Calc 24.2 predates XLOOKUP. Use its exact MATCH+INDEX for the search
# and its evaluated fallback when missing. Unequal ranges are Excel errors.
LOOKUPS = {}
for arg in ARGS:
    LOOKUPS[f'XLOOKUP({arg},B2:B7,C2:C7)'] = f'INDEX(C2:C7,MATCH({arg},B2:B7,0))'
    LOOKUPS[f'XLOOKUP(90,B2:B7,C2:C7,{arg})'] = f'IF(TRUE,{arg},0)'
    for table, result in [(arg, 'C2:C7'), ('B2:B7', arg)]:
        EXCEL[f'XLOOKUP(20,{table},{result})'] = ('#VALUE!', 'Excel requires equal lookup and return dimensions')
EXCEL['XLOOKUP(90,B2:B7,C2:C7,TRUE)'] = ('TRUE', 'Excel logical fallback')


def formulas():
    for spec in SPECS:
        if '{}' in spec:
            for value in ARGS:
                yield spec.format(value)
            continue
        name, rest = spec[:-1].split('(')
        args = rest.split(',')
        yield spec
        for i in range(len(args)):
            for value in ARGS:
                yield name + '(' + ','.join(args[:i] + [value] + args[i + 1:]) + ')'
    yield from EXTRA
    yield from LOOKUPS
    yield from EXCEL


def show(v):
    if isinstance(v, datetime.datetime):
        v = to_excel(v)
    if isinstance(v, float):
        return format(v, '.15g').replace('e+', 'E')
    if isinstance(v, bool):
        return str(v).upper()
    return '' if v is None else str(v)


def generate():
    book = openpyxl.Workbook()
    sheet = book.active
    for row in DATA:
        sheet.append(row)
    cases = list(dict.fromkeys(formulas()))
    for i, formula in enumerate(cases, 21):
        sheet.cell(i, 13, '=' + LOOKUPS.get(formula, formula))
    with TemporaryDirectory() as folder:
        root = Path(folder)
        book.save(root / 'test.xlsx')
        subprocess.run(['soffice', '--headless', '-env:UserInstallation=' + (root/'profile').as_uri(),
                        '--convert-to', 'xlsx', '--outdir', 'out', 'test.xlsx'], cwd=root,
                       env=dict(os.environ, LC_ALL='C.UTF-8'), check=True, stdout=subprocess.DEVNULL)
        result = openpyxl.load_workbook(root / 'out/test.xlsx', data_only=True).active
    print('///|\n// Generated by reference.py with LibreOffice Calc. Columns are formula, displayed result and rationale.')
    print('let reference : String =')
    for i, formula in enumerate(cases, 21):
        value = show(result.cell(i, 13).value)
        answer, note = EXCEL.get(formula, (value, 'Calc proxy ' + LOOKUPS.get(formula, '') if formula in LOOKUPS else ''))
        print(f'  #|{formula}|{answer}|{note}')


if __name__ == '__main__':
    generate()
