// Share the implementation with the Linux runner, which compiles this module
// tree into the executable so Dart FFI can resolve bridge symbols from it.
#[path = "core.rs"]
mod rust_core;

pub use rust_core::{
    PlaybackPosition, TrackInfo, api, audio_engine, audio_io, convert, decoder, discord_rpc, eq,
    logger, metadata, output, plugin_engine, resampler, stereo_enhance,
};

#[cfg(target_os = "windows")]
pub use rust_core::wasapi_exclusive;

#[cfg(target_os = "android")]
pub use rust_core::Java_io_github_vyrovix_vfaqloss_MainActivity_initAudioContext;
