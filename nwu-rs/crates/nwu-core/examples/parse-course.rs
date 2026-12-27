//! Diagnostic helper: `cargo run --example parse-course -- <courseTable.html>`
//! Prints only structural counts/lengths, never course or teacher names.
fn main() {
    let path = std::env::args().nth(1).expect("usage: parse-course <html-file>");
    let html = std::fs::read_to_string(path).expect("read fixture");
    let courses = nwu_core::parsers::parse_course_table_html(&html);
    println!("courses={}", courses.len());
    let mut max_day = 0;
    let mut max_section = 0;
    for c in &courses {
        max_day = max_day.max(c.day_of_week);
        max_section = max_section.max(c.end_section);
        println!(
            "day={} sec={}-{} weeks={}-{} type={} nameLen={} teacherLen={} locLen={} teacherNumeric={}",
            c.day_of_week,
            c.start_section,
            c.end_section,
            c.start_week,
            c.end_week,
            c.week_type,
            c.name.chars().count(),
            c.teacher.chars().count(),
            c.location.chars().count(),
            c.teacher.chars().next().map(|ch| ch.is_ascii_digit()).unwrap_or(false),
        );
    }
    println!("maxDay={max_day} maxSection={max_section}");
}
