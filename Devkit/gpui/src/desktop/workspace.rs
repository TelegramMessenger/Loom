use safer_ffi::prelude::*;

#[ffi_export]
pub fn loom_workspace_reveal(folder: char_p::Ref<'_>, paths: char_p::Ref<'_>) -> bool {
    let files: Vec<String> = paths
        .to_str()
        .split('\n')
        .filter(|path| !path.is_empty())
        .map(str::to_owned)
        .collect();
    loom_win32_shell::reveal(folder.to_str(), &files)
}
