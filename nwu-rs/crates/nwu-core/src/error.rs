use thiserror::Error;

#[derive(Debug, Error)]
pub enum CoreError {
    #[error("网络请求失败: {0}")]
    Http(#[from] reqwest::Error),
    #[error("登录已过期，请重新登录")]
    LoginExpired,
    #[error("登录失败: {0}")]
    Auth(String),
    #[error("解析失败: {0}")]
    Parse(String),
    #[error("尚未登录")]
    NotLoggedIn,
    #[error("{0}")]
    Other(String),
}

pub type Result<T> = std::result::Result<T, CoreError>;
