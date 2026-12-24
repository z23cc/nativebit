# SVG 对照测试

`files/` 里的 SVG 和参考图取自 [resvg](https://github.com/linebender/resvg) 的测试集，提交 `d08bae06`，按 [MIT 许可](files/LICENSE-MIT)使用。文件没有改动。

```sh
python3 -B scripts/check_svg_suite.py            # 只跑 files/
python3 -B scripts/check_svg_suite.py --all -v   # 取回整套测试再跑，列出各组通过数
```

`known.tsv` 列出允许与参考图不同的文件和原因。表外的文件出现差异，或表内的文件已经一致，检查都会失败。`--all` 不跑整组都不支持的滤镜和 `text/` 目录。
