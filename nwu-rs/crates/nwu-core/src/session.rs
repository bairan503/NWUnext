use cookie_store::{Cookie, CookieDomain, CookieStore};
use reqwest::header::HeaderValue;
use reqwest::Url;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;

const EAMS_HOST: &str = "tam.nwupl.edu.cn";

pub(crate) fn is_eams(url: &Url) -> bool {
    url.scheme() == "https" && url.host_str() == Some(EAMS_HOST)
}

fn eams_cookie(cookie: &Cookie<'_>) -> bool {
    matches!(&cookie.domain, CookieDomain::HostOnly(host) | CookieDomain::Suffix(host) if host == EAMS_HOST)
}

#[derive(Default)]
pub(crate) struct SessionCookies {
    store: Mutex<CookieStore>,
    changed: AtomicBool,
}

impl SessionCookies {
    pub(crate) fn restore(&self, saved: &[Cookie<'static>], url: &Url) -> bool {
        let mut store = self.store.lock().unwrap();
        for cookie in saved.iter().filter(|c| eams_cookie(c) && !c.is_expired()) {
            let _ = store.insert(cookie.clone(), url);
        }
        let has_session = store.get_request_values(url).next().is_some();
        has_session
    }

    pub(crate) fn snapshot(&self) -> Vec<Cookie<'static>> {
        let store = self.store.lock().unwrap();
        self.changed.store(false, Ordering::Relaxed);
        store.iter_unexpired().filter(|c| eams_cookie(c)).cloned().collect()
    }

    pub(crate) fn changed(&self) -> bool {
        self.changed.load(Ordering::Relaxed)
    }
}

impl reqwest::cookie::CookieStore for SessionCookies {
    fn set_cookies(&self, headers: &mut dyn Iterator<Item = &HeaderValue>, url: &Url) {
        let mut store = self.store.lock().unwrap();
        for header in headers.filter_map(|header| header.to_str().ok()) {
            let _ = store.parse(header, url);
            if is_eams(url) {
                self.changed.store(true, Ordering::Relaxed);
            }
        }
    }

    fn cookies(&self, url: &Url) -> Option<HeaderValue> {
        let store = self.store.lock().unwrap();
        let header = store.get_request_values(url)
            .map(|(name, value)| format!("{name}={value}"))
            .collect::<Vec<_>>()
            .join("; ");
        if header.is_empty() { return None; }
        let mut value = HeaderValue::from_str(&header).ok()?;
        value.set_sensitive(true);
        Some(value)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use reqwest::cookie::CookieStore as _;

    #[test]
    fn persists_eams_session_cookies_with_original_scope() {
        let page = Url::parse("https://tam.nwupl.edu.cn/eams/stdDetail.action").unwrap();
        let cas = Url::parse("https://authserver.nwupl.edu.cn/authserver/login").unwrap();
        let jar = SessionCookies::default();
        jar.set_cookies(&mut [HeaderValue::from_static("CASTGC=other; Path=/; Secure")].iter(), &cas);
        jar.set_cookies(&mut [
            HeaderValue::from_static("JSESSIONID=example; Path=/eams; Secure; HttpOnly"),
            HeaderValue::from_static("expired=discard; Path=/eams; Max-Age=0"),
        ].iter(), &page);
        let encoded = serde_json::to_vec(&jar.snapshot()).unwrap();
        let saved: Vec<Cookie<'static>> = serde_json::from_slice(&encoded).unwrap();
        assert_eq!(saved.len(), 1);

        let restored = SessionCookies::default();
        assert!(restored.restore(&saved, &page));
        assert_eq!(restored.cookies(&page).unwrap(), "JSESSIONID=example");
        assert!(restored.cookies(&cas).is_none());
        assert!(restored.cookies(&page.join("/other").unwrap()).is_none());
        assert!(restored.cookies(&Url::parse("http://tam.nwupl.edu.cn/eams/").unwrap()).is_none());
    }
}
