"""Optional interop check. Run here with Python 3 and a container with Calc
and python3-openpyxl: python3 xlsx_test.py nb-office.
"""
import base64
import subprocess
import sys
import tempfile
from pathlib import Path


def generate():
    import openpyxl

    book = openpyxl.Workbook()
    data = book.active
    data.title = "My 'Q1' sheet"
    data["A1"] = "  客户 & <样本>  "
    data["A2"] = 42.5
    data["A2"].number_format = "#,##0.00"
    data["A3"] = 45567
    data["A3"].number_format = "yyyy-mm-dd"
    data["B2"] = 2
    data["C2"] = "=SUM(A2:B2)"
    data["D2"] = True
    data["B4"] = "=literal"
    data["B4"].data_type = "s"
    data.column_dimensions["A"].width = 21
    data.merge_cells("A1:C1")
    data.freeze_panes = "B2"
    total = book.create_sheet("Total")
    total["A1"] = "='My ''Q1'' sheet'!C2*2"
    book.save("python.xlsx")
    convert("python.xlsx")


def convert(*files):
    subprocess.run(["soffice", "--headless", "-env:UserInstallation=" + (Path.cwd() / "profile").as_uri(),
                    "--convert-to", "xlsx", "--outdir", "calc", *files], check=True)


def verify():
    import openpyxl
    from openpyxl.utils.datetime import to_excel

    convert("from-python.xlsx", "from-calc.xlsx")
    for folder in [".", "calc"]:
        for source in ["python", "calc"]:
            path = Path(folder) / f"from-{source}.xlsx"
            book = openpyxl.load_workbook(path)
            assert book.sheetnames == ["My 'Q1' sheet", "Total"]
            data, total = book.worksheets
            assert data["A1"].value == "  客户 & <样本>  "
            assert data["A2"].value == 42.5 and data["A2"].number_format == "#,##0.00"
            assert data["A3"].number_format.replace("\\", "") == "yyyy-mm-dd"
            assert to_excel(data["A3"].value) == 45567
            assert data["C2"].value == "=SUM(A2:B2)"
            assert data["D2"].value in (True, "=TRUE()")
            assert data["B4"].value == "=literal" and data["B4"].data_type == "s"
            assert data.column_dimensions["A"].width == 21
            assert str(data.merged_cells) == "A1:C1" and data.freeze_panes == "B2"
            assert total["A1"].value == "='My ''Q1'' sheet'!C2*2"
            cached = openpyxl.load_workbook(path, data_only=True)["Total"]["A1"].value
            assert cached == (89 if folder == "calc" else None)
            print(path, "OK", cached)


CASE = """
///|
test "external XLSX NAME" {
 let x = Xlsx::read(@base64.decode("DATA"))
 let s = "My 'Q1' sheet"
 assert_true(x.book.sheets()==[s,"Total"])
 assert_eq(x.book.value(s,0,0).display(),"  客户 & <样本>  ")
 assert_true(x.book.value(s,1,0)==Number(42.5))
 assert_true(x.book.value(s,2,0)==Number(45567))
 assert_true(x.book.value(s,1,3)==Boolean(true))
 assert_true(x.book.value(s,3,1)==Text("=literal"))
 assert_eq(x.book.input(s,1,2),"=SUM(A2:B2)")
 assert_eq(x.book.input("Total",0,0),"='My ''Q1'' sheet'!C2*2")
 assert_true(x.book.value("Total",0,0)==Number(89))
 assert_true(x.formats[(s,1,0)] is (Builtin(4)|Pattern("#,##0.00")))
 assert_true(x.formats[(s,2,0)] is Pattern(t) && t.contains("yyyy"))
 assert_eq(x.widths[(s,0)],21)
 assert_true(x.frozen[s]==(1,1))
 assert_eq(x.merges[s][0],"A1:C1")
 println("NAME="+@base64.encode(x.write()[:]))
}
"""


def check(container):
    here = Path(__file__).resolve().parent

    def docker(*args):
        return subprocess.check_output(["docker", *args], text=True).strip()

    folder = docker("exec", container, "mktemp", "-d", "/tmp/nativebit.XXXXXXXX")
    location = f"{container}:{folder}/"
    try:
        docker("cp", str(Path(__file__).resolve()), location + "check.py")
        docker("exec", "-w", folder, container, "python3", "check.py", "--generate")
        with tempfile.TemporaryDirectory() as tmp:
            cases = []
            for name, path in [("python", "python.xlsx"), ("calc", "calc/python.xlsx")]:
                data = Path(tmp) / (name + ".xlsx")
                docker("cp", location + path, str(data))
                cases.append(CASE.replace("NAME", name).replace("DATA", base64.b64encode(data.read_bytes()).decode()))
            with tempfile.NamedTemporaryFile(mode="w", prefix="external_", suffix="_wbtest.mbt", dir=here) as test:
                test.write("".join(cases))
                test.flush()
                output = subprocess.check_output(["moon", "test", str(here), "--target", "all", "-f", "external XLSX*"],
                                                 cwd=here.parents[2], text=True)
            for name in ["python", "calc"]:
                results = [row.split("=", 1)[1] for row in output.splitlines() if row.startswith(name + "=")]
                assert len(results) == 4 and len(set(results)) == 1
                dest = Path(tmp) / f"from-{name}.xlsx"
                dest.write_bytes(base64.b64decode(results[0]))
                docker("cp", str(dest), location + dest.name)
        print(docker("exec", "-w", folder, container, "python3", "check.py", "--verify"))
    finally:
        docker("exec", container, "rm", "-r", "--", folder)


if __name__ == "__main__":
    if sys.argv[1] == "--generate":
        generate()
    elif sys.argv[1] == "--verify":
        verify()
    else:
        check(sys.argv[1])
