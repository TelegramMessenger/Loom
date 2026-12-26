use std::{
    fs::File,
    io::{self, BufRead, BufReader},
    os::fd::FromRawFd,
    thread,
};

pub fn redirect() -> io::Result<()> {
    let mut ends = [0; 2];
    if unsafe { libc::pipe2(ends.as_mut_ptr(), libc::O_CLOEXEC) } != 0 {
        return Err(io::Error::last_os_error());
    }
    let [reader, writer] = ends.map(|end| unsafe { File::from_raw_fd(end) });
    for output in [libc::STDOUT_FILENO, libc::STDERR_FILENO] {
        if unsafe { libc::dup2(ends[1], output) } < 0 {
            return Err(io::Error::last_os_error());
        }
    }
    drop(writer);
    thread::Builder::new().name("Output".into()).spawn(move || {
        for line in BufReader::new(reader).split(b'\n').map_while(Result::ok) {
            log::info!("{}", String::from_utf8_lossy(&line));
        }
    })?;
    Ok(())
}
