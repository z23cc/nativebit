# Elm Web fixture for NBAX tests

Start with a fresh `nativebit new` counter (`outside/counter`). Copy the
`app/` and `web/` files here into the project, dropping the `.in` suffix.
Remove `app/counter_wbtest.mbt` and replace `app/counter.mbt` with the probe
(e.g. `../nbax.mbt.in`). See `test_web_nbax` in `scripts/test_nativebit.py`.

The app package imports the NativeBit root as `@nb` and `@element`. Each probe
exports `@app.counter_app() -> @element.App[Int32, @app.Msg]`. The entry starts
at state 0. Run it first with the default driver to check refusal, then replace
the single `WebDriver::new()` in `web/main.mbt` with
`WebDriver::new(nbax_vN=true)` for the version under test and check acceptance.
