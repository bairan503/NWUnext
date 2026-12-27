//! Diagnostic helper: `cargo run --example parse-student -- <stdDetail.html>`
//! Prints only counts and field names, never personal values.
fn main() {
    let path = std::env::args().nth(1).expect("usage: parse-student <html-file>");
    let html = std::fs::read_to_string(path).expect("read fixture");
    let info = nwu_core::parsers::parse_student_detail_html(&html);
    println!(
        "nameLen={} studentIdLen={} collegeLen={} extraCount={}",
        info.name.chars().count(),
        info.student_id.chars().count(),
        info.college.chars().count(),
        info.extra.len()
    );
    println!("keys={}", info.extra.keys().cloned().collect::<Vec<_>>().join(","));
}
