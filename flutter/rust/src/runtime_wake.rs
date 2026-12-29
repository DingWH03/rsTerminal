//! FRB stream adapter for the transport-agnostic runtime wake notifier.

use crate::frb_generated::StreamSink;

pub(crate) use rsterm_engine::runtime_wake::{RuntimeWake, attach_runtime_wake_for};

pub(crate) fn subscribe_stream(wake: &RuntimeWake, sink: StreamSink<u32>) {
    wake.subscribe_sink(move |seq| sink.add(seq).is_ok());
}
