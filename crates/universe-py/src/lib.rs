use pyo3::prelude::*;
use serde::de::DeserializeOwned;
use universe::forms::Form;

pyo3::create_exception!(universe_core, UniverseError, pyo3::exceptions::PyException);

fn err(e: universe::Error) -> PyErr {
    use universe::Error as E;
    let (kind, msg) = match e {
        E::NotFound(m) => ("NotFound", m),
        E::Ambiguous(m) => ("Ambiguous", m),
        E::Busy(m) => ("Busy", m),
        E::Invalid(m) => ("Invalid", m),
        E::Unavailable(m) => ("Unavailable", m),
        E::Io(m) => ("Io", m),
    };
    UniverseError::new_err((kind, msg))
}

fn py_of<T: serde::Serialize + ?Sized>(py: Python<'_>, v: &T) -> PyResult<Py<PyAny>> {
    Ok(pythonize::pythonize(py, v)?.unbind())
}

/// A Python dict/list into the core's type; a shape the type refuses is the core's `Invalid`, as from the CLI.
fn typed<T: DeserializeOwned>(obj: &Bound<'_, PyAny>) -> PyResult<T> {
    let v: serde_json::Value = pythonize::depythonize(obj)?;
    serde_json::from_value(v).map_err(|e| err(e.into()))
}

/// The core, opened once per process; every call releases the GIL and blocks on the runtime.
#[pyclass(frozen)]
struct Core {
    core: universe::core::Core,
    rt: tokio::runtime::Runtime,
}

impl Core {
    fn run<'a, T: Send, F: std::future::Future<Output = universe::Result<T>> + 'a>(
        &'a self,
        py: Python<'_>,
        f: impl FnOnce(&'a universe::core::Core) -> F + Send,
    ) -> PyResult<T> {
        py.detach(|| self.rt.block_on(f(&self.core))).map_err(err)
    }

    fn run_infallible<'a, T: Send, F: std::future::Future<Output = T> + 'a>(
        &'a self,
        py: Python<'_>,
        f: impl FnOnce(&'a universe::core::Core) -> F + Send,
    ) -> T {
        py.detach(|| self.rt.block_on(f(&self.core)))
    }

    fn value<'a, T: Send + serde::Serialize, F: std::future::Future<Output = universe::Result<T>> + 'a>(
        &'a self,
        py: Python<'_>,
        f: impl FnOnce(&'a universe::core::Core) -> F + Send,
    ) -> PyResult<Py<PyAny>> {
        py_of(py, &self.run(py, f)?)
    }

    fn value_infallible<'a, T: Send + serde::Serialize, F: std::future::Future<Output = T> + 'a>(
        &'a self,
        py: Python<'_>,
        f: impl FnOnce(&'a universe::core::Core) -> F + Send,
    ) -> PyResult<Py<PyAny>> {
        py_of(py, &self.run_infallible(py, f))
    }
}

type Progress<'a> = Box<dyn FnMut(u64, u64, &str) + 'a>;

/// A Python `progress(done, total, message)` callable, driven from the detached runtime thread.
fn progress_of(cb: &Option<Py<PyAny>>) -> Option<Progress<'_>> {
    cb.as_ref().map(|p| {
        Box::new(move |done: u64, total: u64, message: &str| {
            Python::attach(|py| {
                if let Err(e) = p.call1(py, (done, total, message)) {
                    e.print(py);
                }
            })
        }) as Progress<'_>
    })
}

#[pymethods]
impl Core {
    #[new]
    fn new(py: Python<'_>) -> PyResult<Self> {
        let rt = tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build().map_err(|e| err(e.into()))?;
        let core = py.detach(|| rt.block_on(universe::core::Core::open())).map_err(err)?;
        Ok(Core { core, rt })
    }

    fn version(&self) -> &'static str {
        universe::build()
    }
    fn data_home(&self) -> String {
        universe::paths::data_home().to_string_lossy().to_string()
    }
    fn state_home(&self) -> String {
        universe::paths::state_home().to_string_lossy().to_string()
    }
    fn onboarded(&self) -> bool {
        self.core.onboarded()
    }
    fn mark_onboarded(&self) -> PyResult<()> {
        self.core.mark_onboarded().map_err(err)
    }
    fn changelog(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        py_of(py, &universe::changelog::releases())
    }
    fn whats_new(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.whats_new())
    }
    fn changelog_media(&self, py: Python<'_>, url: String) -> PyResult<String> {
        self.run(py, |_| async move { universe::changelog::media_file(&url).await.map(|p| p.to_string_lossy().to_string()) })
    }

    /// `fields` names what the caller reads (`title`, `effective.runner`): a thousand whole games hold the GIL for 100 ms on their way to Python.
    #[pyo3(signature = (fields = None))]
    fn list(&self, py: Python<'_>, fields: Option<Vec<String>>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| async move {
            match fields {
                Some(fields) => c.list_of(&fields).await,
                None => c.list().await,
            }
        })
    }
    fn removed(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.removed())
    }
    fn get(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.get(&id).await.map(|r| r.to_json()) })
    }
    fn resolve(&self, py: Python<'_>, query: String) -> Vec<String> {
        self.run_infallible(py, |c| async move { c.resolve(&query).await })
    }
    fn set(&self, py: Python<'_>, id: String, key: String, value: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set(&id, &key, &value).await })
    }
    fn remove(&self, py: Python<'_>, id: String, purge: bool) -> PyResult<()> {
        self.run(py, |c| async move { c.remove(&id, purge).await })
    }
    fn restore(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.restore(&id).await })
    }
    fn uninstall(&self, py: Python<'_>, id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.uninstall(&id).await })
    }
    fn uninstall_via(&self, py: Python<'_>, id: String) -> PyResult<Option<String>> {
        self.run(py, |c| async move { c.uninstall_via(&id).await })
    }
    fn game_data(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.game_data(&id).await })
    }
    fn storage(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.storage())
    }
    fn disk_free(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.disk_free())
    }
    fn trash_leftover(&self, py: Python<'_>, path: String) -> PyResult<()> {
        self.run(py, |c| async move { c.trash_leftover(&path).await })
    }
    fn move_prefix(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.move_prefix(&id).await })
    }
    fn reset_prefix(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.reset_prefix(&id).await })
    }
    #[pyo3(signature = (id, tool, args = Vec::new()))]
    fn prefix_tool(&self, py: Python<'_>, id: String, tool: String, args: Vec<String>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.prefix_tool(&id, &tool, &args).await })
    }
    fn saves_backup(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.saves_backup(&id).await })
    }
    #[pyo3(signature = (id, backup = String::new()))]
    fn saves_restore(&self, py: Python<'_>, id: String, backup: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.saves_restore(&id, &backup).await })
    }
    #[pyo3(signature = (id, action = "status".to_string()))]
    fn saves_cloud(&self, py: Python<'_>, id: String, action: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.saves_cloud(&id, &action).await })
    }
    fn saves_export(&self, py: Python<'_>, id: String, to: String) -> PyResult<String> {
        self.run(py, |c| async move { c.saves_export(&id, &to).await.map(|p| p.to_string_lossy().into_owned()) })
    }
    fn reload(&self, py: Python<'_>) -> PyResult<()> {
        self.run(py, |c| c.reload_config())
    }
    fn reload_settings(&self, py: Python<'_>) -> PyResult<()> {
        self.run(py, |c| c.reload_settings())
    }
    fn reload_game(&self, py: Python<'_>, id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.reload_game(&id).await })
    }
    fn import_lutris(&self, py: Python<'_>, apply: bool) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.import_lutris(apply))
    }
    fn import_roms(&self, py: Python<'_>, apply: bool) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.import_roms(apply))
    }
    fn import_folder(&self, py: Python<'_>, dir: String, apply: bool) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.import_folder(&dir, apply).await })
    }
    fn rescan(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.rescan())
    }
    /// `{runner, exe, title, platform}`; returns the new id.
    fn add_game(&self, py: Python<'_>, spec: &Bound<'_, PyAny>) -> PyResult<String> {
        let v: serde_json::Value = pythonize::depythonize(spec)?;
        self.run(py, |c| async move { c.add_game(&v).await })
    }

    fn runners(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.runners())
    }
    fn set_runner_setting(&self, py: Python<'_>, runner: String, key: String, value: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set_runner_setting(&runner, &key, &value).await })
    }

    #[pyo3(signature = (refresh=false))]
    fn components(&self, py: Python<'_>, refresh: bool) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.components(refresh))
    }
    #[pyo3(signature = (id, version=String::new(), accepted=false, progress=None))]
    fn component_install(&self, py: Python<'_>, id: String, version: String, accepted: bool, progress: Option<Py<PyAny>>) -> PyResult<String> {
        self.run(py, |c| async move {
            let mut p = progress_of(&progress);
            c.component_install(&id, &version, accepted, p.as_deref_mut()).await
        })
    }
    fn component_remove(&self, py: Python<'_>, id: String, version: String) -> PyResult<()> {
        self.run(py, |c| async move { c.component_remove(&id, &version).await })
    }
    fn component_uninstall(&self, py: Python<'_>, id: String) -> PyResult<Vec<String>> {
        self.run(py, |c| async move { c.component_uninstall(&id).await })
    }
    #[pyo3(signature = (on_event, game=String::new(), input=String::new()))]
    fn listen(&self, py: Python<'_>, on_event: Py<PyAny>, game: String, input: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move {
            let hand_over = |event: &universe::voice::Heard| {
                Python::attach(|py| {
                    if let Err(e) = py_of(py, event).and_then(|event| on_event.call1(py, (event,))) {
                        e.print(py);
                    }
                })
            };
            c.listen(&input, &game, hand_over).await
        })
    }
    /// `on_action(id)`, `closed` when the player puts it away.
    fn follow_notice(&self, py: Python<'_>, on_action: Py<PyAny>) -> PyResult<()> {
        self.run(py, |c| async move {
            let tell = |action: &str| {
                Python::attach(|py| {
                    if let Err(e) = on_action.call1(py, (action,)) {
                        e.print(py);
                    }
                })
            };
            c.follow_notice(tell).await
        })
    }
    /// `{title, body, actions: [[id, label]]}`; `None` closes it.
    fn set_notice(&self, notice: Option<&Bound<'_, PyAny>>) -> PyResult<()> {
        self.core.set_notice(notice.map(pythonize::depythonize).transpose()?);
        Ok(())
    }
    fn listen_stop(&self) -> bool {
        self.core.listen_stop()
    }
    fn listen_cancel(&self) -> bool {
        self.core.listen_cancel()
    }
    fn listen_inputs(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.listen_inputs())
    }
    fn listen_ready(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.listen_ready())
    }
    #[pyo3(signature = (progress=None))]
    fn listen_install(&self, py: Python<'_>, progress: Option<Py<PyAny>>) -> PyResult<()> {
        self.run(py, |c| async move {
            let mut p = progress_of(&progress);
            c.listen_install(p.as_deref_mut()).await
        })
    }
    #[pyo3(signature = (id=String::new(), progress=None))]
    fn component_update(&self, py: Python<'_>, id: String, progress: Option<Py<PyAny>>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move {
            let mut p = progress_of(&progress);
            c.component_update(&id, p.as_deref_mut()).await
        })
    }
    fn component_rollback(&self, py: Python<'_>, id: String) -> PyResult<String> {
        self.run(py, |c| async move { c.component_rollback(&id).await })
    }
    fn component_use(&self, py: Python<'_>, id: String, build: String) -> PyResult<()> {
        self.run(py, |c| async move { c.component_use(&id, &build).await })
    }
    fn component_cancel(&self, id: String) -> bool {
        self.core.component_cancel(&id)
    }

    fn extensions(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.extensions())
    }
    #[pyo3(signature = (what, accept=String::new(), progress=None))]
    fn extension_install(&self, py: Python<'_>, what: String, accept: String, progress: Option<Py<PyAny>>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move {
            let mut p = progress_of(&progress);
            c.extension_install(&what, &accept, p.as_deref_mut()).await
        })
    }
    #[pyo3(signature = (id=String::new(), accept=String::new(), progress=None))]
    fn extension_update(&self, py: Python<'_>, id: String, accept: String, progress: Option<Py<PyAny>>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move {
            let mut p = progress_of(&progress);
            c.extension_update(&id, &accept, p.as_deref_mut()).await
        })
    }
    #[pyo3(signature = (launched=false))]
    fn extension_sweep(&self, py: Python<'_>, launched: bool) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.extension_sweep(launched))
    }
    fn extension_told(&self, py: Python<'_>, ids: Vec<String>) -> PyResult<()> {
        self.run(py, |c| async move {
            c.extension_told(&ids);
            Ok(())
        })
    }
    fn extension_picture(&self, py: Python<'_>, url: String) -> PyResult<String> {
        self.run(py, |_| async move { universe::extensions::picture(&url).await.map(|p| p.to_string_lossy().to_string()) })
    }
    fn extension_remove(&self, py: Python<'_>, id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.extension_remove(&id).await })
    }
    fn themes(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        py_of(py, &py.detach(universe::extensions::themes))
    }

    fn current(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.current())
    }
    #[pyo3(signature = (id, screen, splash = String::new()))]
    fn launch(&self, py: Python<'_>, id: String, screen: String, splash: String) -> PyResult<String> {
        self.run(py, |c| async move { c.launch(&id, &screen, &splash).await })
    }
    fn stop(&self, py: Python<'_>, session_id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.stop(&session_id).await })
    }
    fn cancel_launch(&self) -> bool {
        self.core.cancel_launch()
    }
    fn adopt_scope(&self, py: Python<'_>) -> PyResult<String> {
        self.run(py, |c| c.adopt_scope())
    }
    fn session_window(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.session_window())
    }
    fn wait_session_window(&self, py: Python<'_>, session_id: String, timeout_ms: u64) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.wait_session_window(&session_id, std::time::Duration::from_millis(timeout_ms)).await })
    }
    fn focus_session(&self, py: Python<'_>) -> PyResult<()> {
        self.run(py, |c| c.focus_session())
    }
    fn focus_pid(&self, py: Python<'_>, pid: u32) -> PyResult<()> {
        self.run(py, |c| async move { c.focus_pid(pid).await })
    }
    fn host_focus(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.host_focus())
    }
    fn summon(&self, py: Python<'_>) -> PyResult<()> {
        self.run(py, |c| c.summon())
    }
    fn summon_app(&self, py: Python<'_>) -> PyResult<()> {
        self.run(py, |c| c.summon_app())
    }
    fn freeze(&self, py: Python<'_>, on: bool) -> PyResult<()> {
        self.run(py, |c| async move { c.freeze(on).await })
    }
    fn nested(&self) -> bool {
        self.core.nest().is_some()
    }
    fn under_steam(&self) -> bool {
        self.core.under_steam()
    }
    fn desktop_draws_volume(&self, py: Python<'_>) -> PyResult<bool> {
        Ok(self.run_infallible(py, |c| c.desktop_draws_volume()))
    }
    fn session(&self) -> bool {
        universe::nest::session()
    }
    fn system_controls(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.system_controls())
    }
    fn set_system(&self, py: Python<'_>, id: String, value: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set_system(&id, &value).await })
    }
    fn set_system_for(&self, py: Python<'_>, game: String, id: String, value: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set_system_for(&game, &id, &value).await })
    }
    fn set_system_all(&self, py: Python<'_>, game: String, id: String, value: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set_system_all(&game, &id, &value).await })
    }
    fn apply_system(&self, py: Python<'_>) {
        self.run_infallible(py, |c| c.apply_system())
    }
    fn deck_model(&self) -> &'static str {
        universe::deck::model().map_or("", |m| m.id())
    }
    fn nest_game_shown(&self) -> PyResult<bool> {
        self.core.nest_game_shown().map_err(err)
    }
    fn nest_overlay(&self, window: u32, input: bool, opacity: u32) -> PyResult<()> {
        self.core.nest_overlay(window, input, opacity).map_err(err)
    }
    fn nest_frame(&self, py: Python<'_>) -> PyResult<Option<String>> {
        py.detach(|| self.core.nest_frame()).map_err(err)
    }
    fn set_fps_limit(&self, py: Python<'_>, value: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set_fps_limit(&value).await })
    }
    fn runtime(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.runtime().await })
    }
    #[pyo3(signature = (on = None))]
    fn set_mangohud(&self, py: Python<'_>, on: Option<bool>) -> PyResult<bool> {
        self.run(py, |c| async move { c.set_mangohud(on).await })
    }
    #[pyo3(signature = (filter, sharpness = None))]
    fn nest_filter(&self, py: Python<'_>, filter: String, sharpness: Option<u32>) -> PyResult<()> {
        self.run(py, |c| async move { c.nest_filter(&filter, sharpness).await })
    }
    #[pyo3(signature = (change, value = 0))]
    fn volume(&self, py: Python<'_>, change: String, value: u8) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.volume(&change, value).await })
    }
    fn outputs(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.outputs().await })
    }
    fn set_output(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.set_output(&id).await })
    }
    fn network(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |_| universe::network::state())
    }
    fn bluetooth(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |_| universe::bluetooth::state())
    }
    fn power_actions(&self, py: Python<'_>) -> Vec<&'static str> {
        self.run_infallible(py, |c| c.power_actions())
    }
    fn power(&self, py: Python<'_>, action: String) -> PyResult<()> {
        self.run(py, |c| async move { c.power(&action).await })
    }
    fn lock_pin_set(&self) -> bool {
        universe::lock::pin_set()
    }
    fn check_lock_pin(&self, py: Python<'_>, pin: String) -> PyResult<Py<PyAny>> {
        py_of(py, &py.detach(|| universe::lock::check(&pin)).map_err(err)?)
    }
    #[pyo3(signature = (current, new))]
    fn set_lock_pin(&self, py: Python<'_>, current: Option<String>, new: Option<String>) -> PyResult<Py<PyAny>> {
        py_of(py, &py.detach(|| universe::lock::set(current.as_deref(), new.as_deref())).map_err(err)?)
    }
    fn host_gamescope(&self, py: Python<'_>, screen: String) -> Option<Vec<String>> {
        self.run_infallible(py, |c| async move { c.host_gamescope(&screen).await }).map(|(p, a)| std::iter::once(p).chain(a).collect())
    }
    fn keyboard_layout(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| async move { c.keyboard_layout() })
    }
    #[pyo3(signature = (grabbed=None))]
    fn screenshot(&self, py: Python<'_>, grabbed: Option<Py<PyAny>>) -> PyResult<String> {
        self.run(py, |c| async move {
            c.screenshot_with(|| {
                if let Some(cb) = &grabbed {
                    Python::attach(|py| {
                        if let Err(e) = cb.call0(py) {
                            e.print(py);
                        }
                    })
                }
            })
            .await
        })
    }
    #[pyo3(signature = (id, question, on_event, picture=None, dry_run=false, number=0))]
    #[allow(clippy::too_many_arguments)]
    fn ask(
        &self,
        py: Python<'_>,
        id: String,
        question: String,
        on_event: Py<PyAny>,
        picture: Option<String>,
        dry_run: bool,
        number: u64,
    ) -> PyResult<Py<PyAny>> {
        let ask = universe::ask::Ask { question, picture, dry_run, number };
        self.value(py, |c| async move {
            let mut hand_over = |event: &serde_json::Value| {
                Python::attach(|py| {
                    if let Err(e) = py_of(py, event).and_then(|event| on_event.call1(py, (event,))) {
                        e.print(py);
                    }
                })
            };
            c.ask(&id, &ask, &mut hand_over).await
        })
    }
    #[pyo3(signature = (number=0))]
    fn ask_cancel(&self, number: u64) -> bool {
        self.core.ask_cancel(number)
    }
    fn ask_locate(&self, py: Python<'_>, id: String) -> PyResult<usize> {
        self.run(py, |c| async move { c.ask_locate(&id).await })
    }
    fn ask_prepare(&self, py: Python<'_>, id: String) -> PyResult<String> {
        self.run(py, |c| async move { c.ask_prepare(&id).await })
    }
    fn ask_drop(&self) -> bool {
        self.core.ask_drop()
    }
    fn ask_history(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.ask_history(&id).await })
    }
    fn ask_ready(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.ask_ready())
    }
    fn screenshots(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.screenshots(&id).await })
    }
    fn remove_screenshot(&self, py: Python<'_>, id: String, name: String) -> PyResult<()> {
        self.run(py, |c| async move { c.remove_screenshot(&id, &name).await })
    }
    #[pyo3(signature = (id, refresh=false))]
    fn achievements(&self, py: Python<'_>, id: String, refresh: bool) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.achievements(&id, refresh).await })
    }
    fn sessions(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.sessions(&id).await })
    }
    #[pyo3(signature = (period, anchor = String::new(), game = String::new()))]
    fn stats(&self, py: Python<'_>, period: String, anchor: String, game: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.stats(&period, &anchor, &game).await })
    }
    #[pyo3(signature = (id, session_id = String::new(), tail = 0))]
    fn session_log(&self, py: Python<'_>, id: String, session_id: String, tail: usize) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.session_log(&id, &session_id, tail).await })
    }
    fn media(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.media(&id).await })
    }

    fn sources(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.sources())
    }
    fn search_links(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.search_links(&id).await })
    }
    fn open_url(&self, py: Python<'_>, url: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.open_url(&url).await })
    }
    fn login_url(&self, py: Python<'_>, source: String) -> PyResult<String> {
        self.run(py, |c| async move { c.source_login_url(&source).await })
    }
    fn login(&self, py: Python<'_>, source: String, code: String) -> PyResult<String> {
        self.run(py, |c| async move { c.source_login(&source, &code).await })
    }
    fn library(&self, py: Python<'_>, source: String, refresh: bool) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.source_library(&source, refresh).await })
    }
    fn search(&self, py: Python<'_>, source: String, query: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.source_search(&source, &query).await })
    }
    fn info(&self, py: Python<'_>, source: String, game_id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.source_info(&source, &game_id).await })
    }
    #[pyo3(signature = (source, game_id, progress=None))]
    fn install(&self, py: Python<'_>, source: String, game_id: String, progress: Option<Py<PyAny>>) -> PyResult<String> {
        self.run(py, |c| async move {
            let mut p = progress_of(&progress);
            c.source_install(&source, &game_id, p.as_deref_mut()).await
        })
    }
    #[pyo3(signature = (source, game_id, progress=None))]
    fn adopt(&self, py: Python<'_>, source: String, game_id: String, progress: Option<Py<PyAny>>) -> PyResult<String> {
        self.run(py, |c| async move {
            let mut p = progress_of(&progress);
            c.source_adopt(&source, &game_id, p.as_deref_mut()).await
        })
    }
    fn trash(&self, py: Python<'_>, source: String, game_id: String) -> PyResult<String> {
        self.run(py, |c| async move { c.source_trash(&source, &game_id).await })
    }
    fn cancel(&self, source: String, game_id: String) -> bool {
        self.core.source_cancel(&source, &game_id)
    }
    #[pyo3(signature = (source, game_id, progress=None))]
    fn update(&self, py: Python<'_>, source: String, game_id: String, progress: Option<Py<PyAny>>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move {
            let mut p = progress_of(&progress);
            c.source_update(&source, &game_id, p.as_deref_mut()).await
        })
    }
    fn updates(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.source_updates())
    }
    #[pyo3(signature = (id=String::new()))]
    fn check_versions(&self, py: Python<'_>, id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.check_versions(&id).await })
    }
    #[pyo3(signature = (id, build=String::new()))]
    fn mark_current(&self, py: Python<'_>, id: String, build: String) -> PyResult<String> {
        self.run(py, |c| async move { c.mark_current(&id, &build).await })
    }
    #[pyo3(signature = (source, progress=None))]
    fn scan(&self, py: Python<'_>, source: String, progress: Option<Py<PyAny>>) -> PyResult<Vec<String>> {
        self.run(py, |c| async move {
            let mut p = progress_of(&progress);
            c.source_scan(&source, p.as_deref_mut()).await
        })
    }

    #[pyo3(signature = (id, force, progress=None))]
    fn media_refresh(&self, py: Python<'_>, id: String, force: bool, progress: Option<Py<PyAny>>) -> PyResult<(usize, usize)> {
        self.run(py, |c| async move {
            let mut p = progress_of(&progress);
            c.media_refresh(&id, force, p.as_deref_mut()).await
        })
    }
    #[pyo3(signature = (ids, force, progress=None))]
    fn media_refresh_many(&self, py: Python<'_>, ids: Vec<String>, force: bool, progress: Option<Py<PyAny>>) -> PyResult<(usize, usize)> {
        self.run(py, |c| async move {
            let mut p = progress_of(&progress);
            c.media_refresh_many(&ids, force, p.as_deref_mut()).await
        })
    }
    fn media_unfetched(&self, py: Python<'_>) -> Vec<String> {
        self.run_infallible(py, |c| c.media_unfetched())
    }
    fn media_cancel(&self) {
        self.core.media_cancel();
    }
    fn media_set_slot(&self, py: Python<'_>, id: String, slot: String, path: String) -> PyResult<String> {
        self.run(py, |c| async move { c.media_set_slot(&id, &slot, &path).await })
    }
    fn media_set_url(&self, py: Python<'_>, id: String, slot: String, url: String) -> PyResult<String> {
        self.run(py, |c| async move { c.media_set_url(&id, &slot, &url).await })
    }
    fn media_unset(&self, py: Python<'_>, id: String, slot: String) -> PyResult<bool> {
        self.run(py, |c| async move { c.media_unset(&id, &slot).await })
    }
    #[pyo3(signature = (id, slot, page=0))]
    fn media_candidates(&self, py: Python<'_>, id: String, slot: String, page: u32) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.media_candidates(&id, &slot, page).await })
    }
    fn media_search(&self, py: Python<'_>, id: String, query: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.media_search(&id, &query).await })
    }
    fn media_status(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.media_status(&id).await })
    }
    fn media_pin(&self, py: Python<'_>, id: String, provider: String, provider_id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.media_pin(&id, &provider, &provider_id).await })
    }

    fn file_recording(&self, py: Python<'_>, session_id: String, path: String) -> PyResult<String> {
        self.run(py, |c| async move { c.file_recording(&session_id, &path, None).await })
    }
    fn remove_recording(&self, py: Python<'_>, id: String, session_id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.remove_recording(&id, &session_id).await })
    }
    fn remove_journal_entry(&self, py: Python<'_>, id: String, session_id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.remove_journal_entry(&id, &session_id).await })
    }
    fn journal(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.journal(&id).await })
    }
    fn pending_journals(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.pending_journals())
    }
    #[pyo3(signature = (id, session_id, rewrite=false))]
    fn journal_write(&self, py: Python<'_>, id: String, session_id: String, rewrite: bool) -> PyResult<String> {
        self.run(py, |c| async move { c.journal_write(&id, &session_id, rewrite).await })
    }
    #[pyo3(signature = (id=String::new()))]
    fn sweep_journals(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, move |c| async move {
            if id.is_empty() {
                c.sweep_journals().await
            } else {
                c.retry_journals(&id).await
            }
        })
    }
    fn add_entry(&self, py: Python<'_>, session_id: String, entry: &Bound<'_, PyAny>) -> PyResult<()> {
        let entry: universe::journal::Entry = typed(entry)?;
        self.run(py, |c| async move { c.add_entry(&session_id, entry).await })
    }

    fn modules(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.modules())
    }
    fn enable_module(&self, py: Python<'_>, id: String, enabled: bool) -> PyResult<()> {
        self.run(py, |c| async move { c.enable_module(&id, enabled).await })
    }
    fn module_settings(&self, py: Python<'_>, module: String, game_id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.module_settings(&module, &game_id).await })
    }
    fn module_setting_choices(&self, py: Python<'_>, module: String, key: String) -> PyResult<Vec<String>> {
        self.run(py, |c| async move { c.module_setting_choices(&module, &key).await })
    }
    fn set_module_setting(&self, py: Python<'_>, module: String, game_id: String, key: String, value: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set_module_setting(&module, &game_id, &key, &value).await })
    }
    fn enable_source(&self, py: Python<'_>, id: String, enabled: bool) -> PyResult<()> {
        self.run(py, |c| async move { c.enable_source(&id, enabled).await })
    }
    #[pyo3(signature = (source, game_id=String::new()))]
    fn source_settings(&self, py: Python<'_>, source: String, game_id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.source_settings(&source, &game_id).await })
    }
    fn source_setting_choices(&self, py: Python<'_>, source: String, key: String) -> PyResult<Vec<String>> {
        self.run(py, |c| async move { c.source_setting_choices(&source, &key).await })
    }
    #[pyo3(signature = (source, key, value, game_id=String::new()))]
    fn set_source_setting(&self, py: Python<'_>, source: String, key: String, value: String, game_id: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set_source_setting(&source, &game_id, &key, &value).await })
    }
    fn settings(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.settings())
    }
    fn set_setting(&self, py: Python<'_>, key: String, value: String) -> PyResult<()> {
        self.run(py, |c| async move { c.set_setting(&key, &value).await })
    }
    fn screen_mode(&self, py: Python<'_>, screen: String) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| async move { c.screen_mode(&screen).await })
    }
    /// `screen`: a `screen_mode()` dict, or `None` for the screenless choices.
    fn launch_keys(&self, py: Python<'_>, scope: String, screen: Option<&Bound<'_, PyAny>>) -> PyResult<Py<PyAny>> {
        let screen: Option<universe::gamescope::Mode> = screen.map(typed).transpose()?;
        py_of(py, &self.core.launch_keys(&scope, screen).map_err(err)?)
    }
    fn gpu(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.gpu())
    }
    /// `kind`: launch, runner, game, module or source; `id` names the last four. `screen`: a `screen_mode()` dict, or `None`.
    #[pyo3(signature = (kind, id, screen=None))]
    fn form(&self, py: Python<'_>, kind: String, id: String, screen: Option<&Bound<'_, PyAny>>) -> PyResult<Py<PyAny>> {
        let form = Form::parse(&kind, &id).map_err(err)?;
        let screen: Option<universe::gamescope::Mode> = screen.map(typed).transpose()?;
        self.value(py, |c| async move { c.form(&form, screen).await })
    }
    fn set_field(&self, py: Python<'_>, kind: String, id: String, key: String, value: String) -> PyResult<()> {
        let form = Form::parse(&kind, &id).map_err(err)?;
        self.run(py, |c| async move { c.set_field(&form, &key, &value).await })
    }
    fn promote_field(&self, py: Python<'_>, kind: String, id: String, key: String) -> PyResult<()> {
        let form = Form::parse(&kind, &id).map_err(err)?;
        self.run(py, |c| async move { c.promote_field(&form, &key).await })
    }
    fn set_field_all(&self, py: Python<'_>, kind: String, id: String, key: String, value: String) -> PyResult<()> {
        let form = Form::parse(&kind, &id).map_err(err)?;
        self.run(py, |c| async move { c.set_field_all(&form, &key, &value).await })
    }
    fn doctor(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.doctor())
    }
    fn discover(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.discover())
    }
    fn first_run(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.first_run())
    }
    fn steam_add(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value(py, |c| c.steam_add())
    }

    fn controller_state(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.controller_state())
    }
    fn controller_pads(&self, py: Python<'_>) -> PyResult<Py<PyAny>> {
        self.value_infallible(py, |c| c.controller_pads())
    }
    fn set_controller_macro(&self, py: Python<'_>, macro_: &Bound<'_, PyAny>) -> PyResult<()> {
        let m: universe::controller::Macro = typed(macro_)?;
        self.run(py, |c| async move { c.set_controller_macro(m).await })
    }
    fn remove_controller_macro(&self, py: Python<'_>, family: String, button: String, trigger: String) -> PyResult<()> {
        self.run(py, |c| async move { c.remove_controller_macro(&family, &button, &trigger).await })
    }
    /// `[]` leaves the slot unbound, `None` restores the seeds.
    fn set_controller_button(&self, py: Python<'_>, family: String, slot: String, codes: Option<Vec<String>>) -> PyResult<()> {
        self.run(py, |c| async move { c.set_controller_button(&family, &slot, codes).await })
    }
    /// `color` a palette name or `#rrggbb`; `None` forgets the pad's saved light.
    fn set_controller_light(&self, py: Python<'_>, id: String, color: Option<String>, brightness: u8) -> PyResult<()> {
        self.run(py, |c| async move {
            let light = match color {
                None => None,
                Some(text) => {
                    let color = universe::controller::light::parse_color(&text).ok_or_else(|| universe::Error::Invalid(format!("no colour {text}")))?;
                    Some(universe::controller::light::Light { color, percent: brightness.min(100) })
                }
            };
            c.set_controller_light(&id, light).await
        })
    }
    fn controller_reconnect(&self, py: Python<'_>, id: String) -> PyResult<Py<PyAny>> {
        self.value(py, |c| async move { c.controller_reconnect(&id).await })
    }
}

/// The launcher's gamescope command for `screen` from the config alone, so a host re-execs before opening the core; `None` on the desktop.
/// A config that won't load gives the defaults: the launcher inside gamescope is what tells the player.
#[pyfunction]
fn host_gamescope(py: Python<'_>, screen: String) -> PyResult<Option<Vec<String>>> {
    let config = universe::config::Config::load().unwrap_or_default();
    let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().map_err(|e| err(e.into()))?;
    Ok(py.detach(|| rt.block_on(universe::launcher::host_gamescope_for(&config, &screen))).map(|(p, a)| std::iter::once(p).chain(a).collect()))
}

/// config.toml's path when the core refuses its contents (`config::broken`), for the page shown when the core will not open.
#[pyfunction]
fn config_broken(py: Python<'_>) -> Option<String> {
    let path = universe::paths::config_file();
    py.detach(|| universe::config::broken(&path)).then(|| path.to_string_lossy().into_owned())
}

/// The broken config.toml kept beside itself and the file started again on the defaults: the kept file's path, `None` when it loads again.
#[pyfunction]
fn start_on_defaults(py: Python<'_>) -> PyResult<Option<String>> {
    let kept = py.detach(|| universe::config::start_on_defaults(&universe::paths::config_file())).map_err(err)?;
    Ok(kept.map(|p| p.to_string_lossy().into_owned()))
}

/// `controller_state()` and `controller_pads()` from what the controller setup saved, with no core: `{state, pads}`.
#[pyfunction]
fn controller_unopened(py: Python<'_>) -> PyResult<Py<PyAny>> {
    let (config, pads) = py.detach(|| {
        let config = universe::controller::saved(&universe::paths::config_file());
        let pads = universe::controller::watch::enumerate_json(&config);
        (config, pads)
    });
    py_of(py, &serde_json::json!({"state": universe::controller::state_json(&config), "pads": pads}))
}

/// The fake core's forms: the core's own, built from the views it hands over (`forms::Inputs`).
#[pyfunction]
#[pyo3(name = "_form_fields", signature = (kind, id, inputs, screen=None))]
fn form_fields(py: Python<'_>, kind: String, id: String, inputs: &Bound<'_, PyAny>, screen: Option<&Bound<'_, PyAny>>) -> PyResult<Py<PyAny>> {
    let form = Form::parse(&kind, &id).map_err(err)?;
    let inputs: universe::forms::Inputs = typed(inputs)?;
    let screen: Option<universe::gamescope::Mode> = screen.map(typed).transpose()?;
    py_of(py, &universe::forms::fields(&form, &inputs, screen).map_err(err)?)
}

/// The writes `Core.set_field` makes, for the fake core to make with its own setters.
#[pyfunction]
#[pyo3(name = "_set_writes")]
fn set_writes(py: Python<'_>, kind: String, id: String, key: String, value: String) -> PyResult<Py<PyAny>> {
    let form = Form::parse(&kind, &id).map_err(err)?;
    py_of(py, &universe::forms::set_writes(&form, &key, &value))
}

/// The writes `Core.set_field_all` makes, or with `value=None` `Core.promote_field`.
#[pyfunction]
#[pyo3(name = "_all_games_writes")]
fn all_games_writes(py: Python<'_>, kind: String, id: String, key: String, value: Option<String>, inputs: &Bound<'_, PyAny>) -> PyResult<Py<PyAny>> {
    let form = Form::parse(&kind, &id).map_err(err)?;
    let inputs: universe::forms::Inputs = typed(inputs)?;
    py_of(py, &universe::forms::all_games_writes(&form, &key, value.as_deref(), &inputs).map_err(err)?)
}

#[pymodule]
fn universe_core(m: &Bound<'_, PyModule>) -> PyResult<()> {
    universe::init_tracing();
    m.add_class::<Core>()?;
    m.add_function(wrap_pyfunction!(host_gamescope, m)?)?;
    m.add_function(wrap_pyfunction!(config_broken, m)?)?;
    m.add_function(wrap_pyfunction!(start_on_defaults, m)?)?;
    m.add_function(wrap_pyfunction!(controller_unopened, m)?)?;
    m.add_function(wrap_pyfunction!(form_fields, m)?)?;
    m.add_function(wrap_pyfunction!(set_writes, m)?)?;
    m.add_function(wrap_pyfunction!(all_games_writes, m)?)?;
    m.add("UniverseError", m.py().get_type::<UniverseError>())?;
    Ok(())
}
