use safer_ffi::prelude::*;
use std::sync::{Mutex, PoisonError};
use windows::{
    Networking::Connectivity::{
        ConnectionProfile, NetworkConnectivityLevel, NetworkCostType, NetworkInformation, NetworkStatusChangedEventHandler,
    },
    core::Result,
};

const LOCAL: u32 = 0x20;
const INTERNET: u32 = 0x40;
const FIXED: u32 = 0x2;
const VARIABLE: u32 = 0x4;
const OVER_LIMIT: u32 = 0x10000;
const ROAMING: u32 = 0x40000;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LoomNetwork {
    connectivity: u32,
    cost: u32,
    known: bool,
}

static OBSERVED: Mutex<bool> = Mutex::new(false);

fn network(level: NetworkConnectivityLevel, cost: NetworkCostType, over_limit: bool, roaming: bool) -> LoomNetwork {
    let connectivity = match level {
        NetworkConnectivityLevel::None => 0,
        NetworkConnectivityLevel::InternetAccess => INTERNET,
        _ => LOCAL,
    };
    let cost = match cost {
        NetworkCostType::Fixed => FIXED,
        NetworkCostType::Variable => VARIABLE,
        _ => 0,
    };
    let limits = if over_limit { OVER_LIMIT } else { 0 } | if roaming { ROAMING } else { 0 };
    LoomNetwork { connectivity, cost: cost | limits, known: true }
}

fn describe(profile: &ConnectionProfile) -> Result<LoomNetwork> {
    let cost = profile.GetConnectionCost()?;
    Ok(network(profile.GetNetworkConnectivityLevel()?, cost.NetworkCostType()?, cost.OverDataLimit()?, cost.Roaming()?))
}

#[ffi_export]
pub fn loom_network_state() -> LoomNetwork {
    match NetworkInformation::GetInternetConnectionProfile() {
        Ok(profile) => describe(&profile).unwrap_or_default(),
        Err(error) if error.code().is_ok() => LoomNetwork { known: true, ..Default::default() },
        Err(_) => LoomNetwork::default(),
    }
}

#[ffi_export]
pub fn loom_network_observe(changed: extern "C" fn()) {
    let mut observed = OBSERVED.lock().unwrap_or_else(PoisonError::into_inner);
    if !*observed {
        let handler = NetworkStatusChangedEventHandler::new(move |_| {
            changed();
            Ok(())
        });
        *observed = NetworkInformation::NetworkStatusChanged(&handler).is_ok();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn levels_and_costs_become_flags() {
        use {NetworkConnectivityLevel as Level, NetworkCostType as Cost};
        let flags = |level, cost, over_limit, roaming| {
            let state = network(level, cost, over_limit, roaming);
            assert!(state.known);
            (state.connectivity, state.cost)
        };
        assert_eq!(flags(Level::None, Cost::Unknown, false, false), (0, 0));
        assert_eq!(flags(Level::ConstrainedInternetAccess, Cost::Fixed, false, true), (0x20, 0x40002));
        assert_eq!(flags(Level::InternetAccess, Cost::Unrestricted, false, false), (0x40, 0));
        assert_eq!(flags(Level::InternetAccess, Cost::Variable, true, false), (0x40, 0x10004));
    }

    #[test]
    fn windows_answers_and_accepts_an_observer() {
        extern "C" fn changed() {}
        assert!(loom_network_state().known);
        loom_network_observe(changed);
        assert!(*OBSERVED.lock().unwrap());
    }
}
