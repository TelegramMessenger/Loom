pub fn run() -> bool {
    loom_gpui::surface_lifecycle()
}

#[cfg(test)]
mod tests {
    #[test]
    fn resize_minimize_restore_and_lost_surface() {
        assert!(crate::run());
    }
}
