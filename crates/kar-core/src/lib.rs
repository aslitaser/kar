//! Types and traits shared by kar's components.

use thiserror::Error;

#[derive(Debug, Error)]
pub enum HypervisorError {
    #[error("hypervisor unavailable: {0}")]
    Unavailable(String),
}

/// The host-side interface to a hypervisor backend.
pub trait Hypervisor: Send + Sync {
    /// Check whether the backend is available on this host.
    fn check_available(&self) -> Result<(), HypervisorError>;
}
