//! Rust core for the NWUPL (西北政法大学) EAMS course assistant.
//!
//! The crate is UI-agnostic: it performs the CAS login with the same
//! AES password encryption the official login page uses, keeps the session
//! cookies inside a `reqwest` cookie store and exposes typed EAMS queries.

pub mod campus;
pub mod auth;
pub mod bridge;
pub mod client;
pub mod crypto;
pub mod credentials;
pub mod error;
pub mod models;
pub mod parsers;
pub mod schedule;
mod session;
pub mod selection;

pub use client::NwuClient;
pub use error::{CoreError, Result};
