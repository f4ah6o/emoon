///|
/// A gpui.mbt WindowView that drives an ElectronRuntime + Crater PaintBridge.
pub struct ElectronWindowView {
  runtime : @electron.ElectronRuntime
  tick_ms : Int
  mut last_frame : @paint_bridge.RenderedFrame?
  mut render_count : Int
  mut click_count : Int
  mut last_width : Double
  mut last_height : Double
  mut last_scale : Double
}

///|
pub fn ElectronWindowView::new(
  runtime : @electron.ElectronRuntime,
  tick_ms? : Int = 16,
) -> ElectronWindowView {
  {
    runtime,
    tick_ms,
    last_frame: None,
    render_count: 0,
    click_count: 0,
    last_width: 0.0,
    last_height: 0.0,
    last_scale: 0.0,
  }
}

///|
pub fn ElectronWindowView::last_frame(
  self : ElectronWindowView,
) -> @paint_bridge.RenderedFrame? {
  self.last_frame
}

///|
pub fn ElectronWindowView::render_count(self : ElectronWindowView) -> Int {
  self.render_count
}

///|
pub fn ElectronWindowView::click_count(self : ElectronWindowView) -> Int {
  self.click_count
}

///|
/// Run an already-booted `ElectronRuntime` on any `gpui.mbt` `@platform.Backend`.
pub fn[B : @platform.Backend] run_on_backend(
  backend : B,
  window : @platform.WindowId,
  runtime : @electron.ElectronRuntime,
  timeout_ms? : Int = 16,
  max_ticks? : Int? = None,
  present_on_start? : Bool = true,
) -> Result[@app.WindowRunOutcome, @diagnostics.FrameworkError] {
  let view = ElectronWindowView::new(runtime, tick_ms=timeout_ms)
  @app.run_window(
    backend,
    window,
    view,
    timeout_ms~,
    max_ticks~,
    present_on_start~,
  )
}

///|
pub impl @app.WindowView for ElectronWindowView with handle_event(
  self,
  event,
  metrics,
) {
  match event.kind() {
    @platform.EventKind::CloseRequested => Ok(@app.EventOutcome::close())
    @platform.EventKind::ExitRequested => Ok(@app.EventOutcome::exit())
    @platform.EventKind::Resized(_) =>
      if metrics.width() != self.last_width ||
        metrics.height() != self.last_height {
        Ok(@app.EventOutcome::repaint())
      } else {
        Ok(@app.EventOutcome::none())
      }
    @platform.EventKind::ScaleChanged => Ok(@app.EventOutcome::repaint())
    @platform.EventKind::Input(input) =>
      match input {
        @primitives.InputEvent::KeyPressed(
          key=@primitives.Key::Escape,
          repeat=false,
          ..
        ) => Ok(@app.EventOutcome::close())
        @primitives.InputEvent::PointerButtonPressed(
          position~,
          button=@primitives.MouseButton::Primary,
          modifiers=_
        ) =>
          match self.last_frame {
            Some(frame) =>
              match frame.hit_test_id(position.x(), position.y()) {
                Some(target_id) => {
                  self.click_count = self.click_count + 1
                  match self.runtime.dispatch_click(target_id) {
                    Ok(_) =>
                      if self.runtime.is_quit_requested() {
                        Ok(@app.EventOutcome::exit())
                      } else if self.runtime.is_dom_dirty() {
                        Ok(@app.EventOutcome::repaint())
                      } else {
                        Ok(@app.EventOutcome::none())
                      }
                    Err(msg) =>
                      Err(
                        @diagnostics.FrameworkError::new(
                          @diagnostics.ErrorCode::CallbackFailure,
                          "dispatch_click",
                          message=msg,
                        ),
                      )
                  }
                }
                None => Ok(@app.EventOutcome::none())
              }
            None => Ok(@app.EventOutcome::none())
          }
        _ => Ok(@app.EventOutcome::none())
      }
    _ => Ok(@app.EventOutcome::none())
  }
}

///|
pub impl @app.WindowView for ElectronWindowView with scene(self, metrics) {
  let html = match self.runtime.current_html() {
    Ok(h) => h
    Err(msg) =>
      return Err(
        @diagnostics.FrameworkError::new(
          @diagnostics.ErrorCode::NativeFailure,
          "current_html",
          message=msg,
        ),
      )
  }
  let frame = match
    @paint_bridge.render_html_to_scene(
      html,
      self.runtime.css_files(),
      metrics.width(),
      metrics.height(),
      metrics.scale(),
      svg_assets=self.runtime.svg_assets(),
    ) {
    Ok(f) => f
    Err(msg) =>
      return Err(
        @diagnostics.FrameworkError::new(
          @diagnostics.ErrorCode::NativeFailure,
          "render_html_to_scene",
          message=msg,
        ),
      )
  }
  self.runtime.clear_dom_dirty()
  self.last_frame = Some(frame)
  self.last_width = metrics.width()
  self.last_height = metrics.height()
  self.last_scale = metrics.scale()
  self.render_count = self.render_count + 1
  Ok(frame.snapshot)
}

///|
pub impl @app.WindowView for ElectronWindowView with after_present(
  _self,
  _metrics,
) {
  Ok(@app.EventOutcome::none())
}

///|
pub impl @app.WindowView for ElectronWindowView with on_idle(self, _metrics) {
  match self.runtime.tick(self.tick_ms) {
    Ok(_) => ()
    Err(msg) =>
      return Err(
        @diagnostics.FrameworkError::new(
          @diagnostics.ErrorCode::CallbackFailure,
          "timer_tick",
          message=msg,
        ),
      )
  }
  if self.runtime.is_quit_requested() {
    Ok(@app.EventOutcome::exit())
  } else if self.runtime.is_dom_dirty() {
    Ok(@app.EventOutcome::repaint())
  } else {
    Ok(@app.EventOutcome::none())
  }
}
