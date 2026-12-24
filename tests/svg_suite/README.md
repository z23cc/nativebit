# SVG 对照测试

`files/` 里的 SVG 和参考图取自 [resvg](https://github.com/linebender/resvg) 的测试集，提交 `d08bae06`，按 [MIT 许可](files/LICENSE-MIT)使用。文件没有改动。

```sh
python3 -B scripts/check_svg_suite.py            # 只跑 files/
python3 -B scripts/check_svg_suite.py --all -v   # 取回整套测试再跑，列出各组通过数
```

一个文件算通过，要同时满足三条：误差大的像素不超过 0.2%，平均误差不超过 1，误差大且连成一片的像素不超过 60 个。最后一条用来发现画错的小图形。

`known.tsv` 列出允许与参考图不同的文件、失败的方式和原因。方式有三种：`pixels` 是像素不同而且没有报告，`missing` 是报告了缺少的功能，`error` 是文件被拒绝。表外的文件出现差异，表内的文件已经一致，或者换了一种失败方式，检查都会失败。`--all` 不跑整组都不支持的滤镜和 `text/` 目录。

`text/` 目录在 macOS 上用 `--text` 单独运行，只列出通过数，不影响检查结果。`text/tspan/` 里的 `with-clip-path`、`with-filter`、`with-mask` 和 `with-opacity` 与参考图不同：参考图不给 `tspan` 应用这些效果，Chromium 和 WebKit 会应用，这里与浏览器一致。
