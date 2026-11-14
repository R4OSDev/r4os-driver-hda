const std = @import("std");
const r4os = @import("r4os");
const pcm = r4os.audio_pcm;
const stream_ring = @import("stream_ring.zig");
const idle_drain = @import("idle_drain.zig");
const close_diagnostics = @import("close_diagnostics.zig");
const work_gate = @import("work_gate.zig");
const controller_policy = @import("controller_policy.zig");
const controller_reset = @import("controller_reset.zig");
const dma_coherency = @import("dma_coherency.zig");
const command_ring = @import("command_ring.zig");
const codec_inventory = @import("codec_inventory.zig");
const codec_topology = @import("codec_topology.zig");
const codec_program = @import("codec_program.zig");
const stream_hardware = @import("stream_hardware.zig");
const irq_recovery = @import("irq_recovery.zig");
const lifecycle = @import("lifecycle.zig");
const hdmi = @import("hdmi.zig");
const output_snapshot = @import("output_snapshot.zig");
const eld_probe = @import("eld_probe.zig");
const playback_cursor = @import("playback_cursor.zig");
const amd_hdmi = @import("amd_hdmi.zig");

comptime {
    if (!@import("builtin").is_test) asm (r4os.technical2.driverEntriesAsm("hda_init", "hda_shutdown"));
}

const CLASS_MULTIMEDIA: u8 = 0x04;
const SUBCLASS_HDA: u8 = 0x03;

const REG_GCAP: u64 = 0x00;
const REG_VMIN: u64 = 0x02;
const REG_VMAJ: u64 = 0x03;
const REG_OUTPAY: u64 = 0x04;
const REG_INPAY: u64 = 0x06;
const REG_GCTL: u64 = 0x08;
const REG_STATESTS: u64 = 0x0E;
const REG_INTCTL: u64 = 0x20;
const REG_INTSTS: u64 = 0x24;
const REG_CORBLBASE: u64 = 0x40;
const REG_CORBUBASE: u64 = 0x44;
const REG_CORBWP: u64 = 0x48;
const REG_CORBRP: u64 = 0x4A;
const REG_CORBCTL: u64 = 0x4C;
const REG_CORBSTS: u64 = 0x4D;
const REG_CORBSIZE: u64 = 0x4E;
const REG_RIRBLBASE: u64 = 0x50;
const REG_RIRBUBASE: u64 = 0x54;
const REG_RIRBWP: u64 = 0x58;
const REG_RINTCNT: u64 = 0x5A;
const REG_RIRBCTL: u64 = 0x5C;
const REG_RIRBSTS: u64 = 0x5D;
const REG_RIRBSIZE: u64 = 0x5E;
const REG_ICOI: u64 = 0x60;
const REG_ICII: u64 = 0x64;
const REG_ICIS: u64 = 0x68;
const REG_DPLBASE: u64 = 0x70;
const REG_DPUBASE: u64 = 0x74;
const REG_STREAM_BASE: u64 = 0x80;
const STREAM_DESC_SIZE: u64 = 0x20;

const SD_CTL: u64 = 0x00;
const SD_STS: u64 = 0x03;
const SD_LPIB: u64 = 0x04;
const SD_CBL: u64 = 0x08;
const SD_LVI: u64 = 0x0C;
const SD_FORMAT: u64 = 0x12;
const SD_BDPL: u64 = 0x18;
const SD_BDPU: u64 = 0x1C;

const GCTL_CRST: u32 = 0x0000_0001;
const INTCTL_GIE: u32 = 0x8000_0000;
const ICIS_BUSY: u16 = 0x0001;
const ICIS_VALID: u16 = 0x0002;
const CORBRP_RESET: u16 = 0x8000;
const CORBCTL_RUN: u8 = 0x02;
const CORBSTS_MEMORY_ERROR: u8 = 0x01;
const RIRBWP_RESET: u16 = 0x8000;
const RIRBCTL_RESPONSE_ENABLE: u8 = 0x01;
const RIRBCTL_DMA_ENABLE: u8 = 0x02;
const RIRBSTS_RESPONSE: u8 = 0x01;
const RIRBSTS_OVERRUN: u8 = 0x04;
const RIRBSTS_CLEAR: u8 = RIRBSTS_RESPONSE | RIRBSTS_OVERRUN;
const SD_CTL_SRST: u32 = 0x0000_0001;
const SD_CTL_RUN: u32 = 0x0000_0002;
const SD_CTL_IOCE: u32 = 0x0000_0004;
const SD_CTL_FEIE: u32 = 0x0000_0008;
const SD_CTL_DEIE: u32 = 0x0000_0010;
const SD_CTL_IRQ_ENABLE: u32 = SD_CTL_IOCE | SD_CTL_FEIE | SD_CTL_DEIE;
const SD_CTL_DIRECTION_OUTPUT: u32 = 1 << 19;
const SD_CTL_STREAM_SHIFT: u5 = 20;
const SD_STS_BCIS: u8 = 0x04;
const SD_STS_FIFOE: u8 = 0x08;
const SD_STS_DESE: u8 = 0x10;
const SD_STS_CLEAR: u8 = SD_STS_BCIS | SD_STS_FIFOE | SD_STS_DESE;
const DPLBASE_ENABLE: u32 = 1;
const DPLBASE_ADDRESS_MASK: u32 = 0xFFFF_FF80;

const STREAM_GUARD: u32 = 10_000;
const MAX_CONTROLLER_CANDIDATES: usize = 4;
const MAX_CODECS: usize = codec_inventory.max_codec_addresses;
const MAX_CODEC_NODES: usize = codec_inventory.max_nodes;
const DMA_BUFFER_COUNT: usize = 64;
const DMA_BUFFER_BYTES: usize = 480 * pcm.TARGET_FRAME_BYTES;
const DMA_RING_BYTES: usize = DMA_BUFFER_COUNT * DMA_BUFFER_BYTES;
const PCM_QUEUE_BYTES: usize = DMA_BUFFER_BYTES * 64;
const PREFILL_PERIODS: usize = 2;
const BUFFER_TARGET_PERIODS: usize = 32;
const DMA_WINDOW_MS: u64 = DMA_BUFFER_COUNT * 10;
const POSITION_SKEW_BYTES: u32 = DMA_BUFFER_BYTES * 2;
const POSITION_FAILURE_LIMIT: u8 = 3;
const HARDWARE_BYTES_PER_SECOND: u32 = pcm.TARGET_RATE * pcm.TARGET_FRAME_BYTES;
const DRAIN_POSTROLL_PERIODS: usize = 3;
const CARRIER_LEAD_PERIODS: usize = 2;
// Bounded acquisition only after a physical HDMI clock start. The Hisense
// hardware probe loses a 0.5s cold signal, but preserves it after 1s of real
// zero PCM. Subsequent tones keep this carrier and incur no repeated wait.
const CARRIER_ACQUIRE_MS: u64 = 1000;
const IRQ_ROUTE_CAPACITY: usize = 1;
const WORK_HANDLE_CAPACITY: usize = 2;
const REFILL_DEADLINE_MS: u64 = 10;
const REFILL_BUDGET_MS: u64 = 2;
const HDA_BDL_IOC: u32 = 0x0000_0001;
const HDA_FORMAT_BASE_48K: u16 = 0 << 14;
const HDA_FORMAT_BITS_16: u16 = 1 << 4;
const HDA_FORMAT_STEREO: u16 = 1;
const HDA_FORMAT_48K_STEREO_S16: u16 =
    HDA_FORMAT_BASE_48K | HDA_FORMAT_BITS_16 | HDA_FORMAT_STEREO;
comptime {
    if (HDA_FORMAT_48K_STEREO_S16 != 0x0011) {
        @compileError("HDA 48-kHz stereo S16 stream format must be 0x0011");
    }
}
const MIN_RATE: u32 = 8000;
const MAX_RATE: u32 = 192_000;
// 32 Zielperioden, eine Teilperiode und drei Postrollperioden benoetigen im
// schlechtesten regulaeren Fall 360 ms. Der Shutdown erhaelt etwas Reserve.
const DRAIN_WAIT_MS: u64 = 400;
const RUN_CLEAR_TIMEOUT_MS: u64 = 10;
const RESET_TIMEOUT_MS: u64 = 100;
const CODEC_WAKE_TIMEOUT_MS: u64 = 100;
const COMMAND_DMA_STOP_TIMEOUT_MS: u64 = 100;
const COMMAND_TIMEOUT_MS: u64 = 100;
comptime {
    if (DRAIN_WAIT_MS < (BUFFER_TARGET_PERIODS + 1 + DRAIN_POSTROLL_PERIODS) * 10) {
        @compileError("HDA drain deadline must cover target queue, tail and postroll");
    }
}

const PARAM_VENDOR_ID: u8 = 0x00;
const PARAM_REVISION_ID: u8 = 0x02;
const PARAM_SUB_NODE_COUNT: u8 = 0x04;
const PARAM_FUNCTION_GROUP_TYPE: u8 = 0x05;
const PARAM_AUDIO_WIDGET_CAPS: u8 = 0x09;
const PARAM_PCM_SIZE_RATE: u8 = 0x0A;
const PARAM_STREAM_FORMATS: u8 = 0x0B;
const PARAM_PIN_CAPS: u8 = 0x0C;
const PARAM_AMP_IN_CAPS: u8 = 0x0D;
const PARAM_CONNECTION_LIST_LENGTH: u8 = 0x0E;
const PARAM_POWER_STATES: u8 = 0x0F;
const PARAM_AMP_OUT_CAPS: u8 = 0x12;
const VERB_GET_CONFIG_DEFAULT: u16 = 0xF1C;
const VERB_GET_STREAM_FORMAT: u16 = 0xA00;
const VERB_GET_POWER_STATE: u16 = 0xF05;
const VERB_GET_PIN_SENSE: u16 = 0xF09;
const VERB_SET_STREAM_FORMAT: u16 = 0x2;
const VERB_SET_AMP_GAIN_MUTE: u16 = 0x3;
const VERB_SET_CONNECTION_SELECT: u16 = 0x701;
const VERB_SET_POWER_STATE: u16 = 0x705;
const VERB_SET_STREAM_CHANNEL: u16 = 0x706;
const VERB_SET_PIN_CONTROL: u16 = 0x707;
const VERB_SET_PIN_SENSE: u16 = 0x709;
const VERB_SET_EAPD: u16 = 0x70C;
const FUNCTION_GROUP_AUDIO: u8 = 0x01;
const WIDGET_AUDIO_OUTPUT: u8 = 0x00;
const WIDGET_AUDIO_MIXER: u8 = 0x02;
const WIDGET_AUDIO_SELECTOR: u8 = 0x03;
const WIDGET_PIN_COMPLEX: u8 = 0x04;
const WIDGET_CAP_STEREO: u32 = 1 << 0;
const WIDGET_CAP_IN_AMP: u32 = 1 << 1;
const WIDGET_CAP_OUT_AMP: u32 = 1 << 2;
const WIDGET_CAP_AMP_OVERRIDE: u32 = 1 << 3;
const WIDGET_CAP_FORMAT_OVERRIDE: u32 = 1 << 4;
const WIDGET_CAP_CONNECTION_LIST: u32 = 1 << 8;
const WIDGET_CAP_DIGITAL: u32 = 1 << 9;
const WIDGET_CAP_POWER: u32 = 1 << 10;
const PIN_CAP_TRIGGER_REQUIRED: u32 = 1 << 1;
const PIN_CAP_PRESENCE_DETECT: u32 = 1 << 2;
const PIN_CAP_HEADPHONE_DRIVE: u32 = 1 << 3;
const PIN_CAP_OUTPUT: u32 = 1 << 4;
const PIN_CAP_EAPD: u32 = 1 << 16;
const PIN_CONTROL_OUT_ENABLE: u8 = 0x40;
const PIN_CONTROL_HEADPHONE_ENABLE: u8 = 0x80;
const PIN_SENSE_PRESENCE: u32 = 1 << 31;
const PIN_DEFAULT_NO_PRESENCE: u32 = 1 << 8;
const FIRST_STREAM_ID: u8 = 1;
const FIRST_CHANNEL_ID: u8 = 0;
const JACK_POLL_MS: u64 = 250;
const PIN_DEFAULT_DEVICE_SHIFT: u5 = 20;
const PIN_DEFAULT_DEVICE_MASK: u32 = 0x0F;
const PIN_DEFAULT_CONNECTIVITY_SHIFT: u5 = 30;
const PIN_DEFAULT_CONNECTIVITY_MASK: u32 = 0x03;
const PIN_CONNECTIVITY_NONE: u8 = 1;
const PIN_DEVICE_LINE_OUT: u8 = 0;
const PIN_DEVICE_SPEAKER: u8 = 1;
const PIN_DEVICE_HEADPHONE: u8 = 2;
const PIN_DEVICE_SPDIF_OUT: u8 = 4;
const PIN_DEVICE_DIGITAL_OTHER_OUT: u8 = 5;

const InitStage = enum(u8) {
    none,
    pci,
    mmio,
    reset,
    transport,
    discovery,
    route,
    stream_dma,
    position_dma,
    irq,
    backend,
    work,
    ready,
    teardown,
    failed,
};

const TransportMode = enum(u8) {
    none,
    corb_rirb,
    immediate,
};

const WidgetInfo = struct {
    present: bool = false,
    node: u8 = 0,
    afg_node: u8 = 0,
    kind: u8 = 0xFF,
    caps: u32 = 0,
    pin_caps: u32 = 0,
    pin_config: u32 = 0,
    pcm_caps: u32 = 0,
    stream_caps: u32 = 0,
    amp_in_caps: u32 = 0,
    amp_out_caps: u32 = 0,
    power_caps: u32 = 0,
};

const AfgInfo = struct {
    present: bool = false,
    node: u8 = 0,
    pcm_caps: u32 = 0,
    stream_caps: u32 = 0,
    amp_in_caps: u32 = 0,
    amp_out_caps: u32 = 0,
    power_caps: u32 = 0,
};

const CodecInfo = struct {
    present: bool = false,
    address: u8 = 0xFF,
    vendor_id: u32 = 0,
    revision_id: u32 = 0,
    root_start: u8 = 0,
    root_count: u8 = 0,
    afg_node: u8 = 0,
    afg_count: u16 = 0,
    afg_nodes: [MAX_CODEC_NODES]u8 = .{0} ** MAX_CODEC_NODES,
    discovered_widgets: u16 = 0,
    output_count: u16 = 0,
    analog_output_pin_count: u16 = 0,
    digital_output_pin_count: u16 = 0,
    pin_count: u16 = 0,
    mixer_count: u16 = 0,
    selector_count: u16 = 0,
    afgs: [MAX_CODEC_NODES]AfgInfo = .{AfgInfo{}} ** MAX_CODEC_NODES,
    widgets: [MAX_CODEC_NODES]WidgetInfo = .{WidgetInfo{}} ** MAX_CODEC_NODES,
    topology: codec_topology.Graph = .{},
};

const OutputCandidate = struct {
    found: bool = false,
    codec: u8 = 0xFF,
    afg: u8 = 0,
    converter: u8 = 0,
    converter_caps: u32 = 0,
    pin: u8 = 0,
    pin_widget_caps: u32 = 0,
    pin_caps: u32 = 0,
    pin_config: u32 = 0,
    role: codec_program.PinRole = .line_out,
    sink: hdmi.Sink = .{},
    pcm_caps: u32 = 0,
    stream_caps: u32 = 0,
    route: codec_topology.Route = .{},
};

const ControllerCandidateSnapshot = struct {
    present: bool = false,
    bus: u8 = 0,
    device: u8 = 0,
    function: u8 = 0,
    vendor_id: u16 = 0,
    device_id: u16 = 0,
    interrupt_line: u8 = 0,
    evidence: controller_policy.Evidence = .{},
};

const BdlEntry = extern struct {
    addr: u64 = 0,
    length: u32 = 0,
    flags: u32 = 0,
};

const RirbEntry = extern struct {
    response: u32 = 0,
    extended: u32 = 0,
};

const State = struct {
    api: *const r4os.abi.DriverApi2 = undefined,
    backend_name: [32:0]u8 = .{0} ** 32,
    pcm_queue_storage: [PCM_QUEUE_BYTES]u8 = undefined,
    route_program_plan: codec_program.ProgramPlan = .{},
    initialized: bool = false,
    info: r4os.abi.PciDeviceInfo = .{},
    coherency: dma_coherency.Configuration = .{},
    mmio: r4os.abi.MmioRegion = .{},
    controller_candidate_count: u8 = 0,
    controller_rejected_count: u8 = 0,
    controller_candidates: [MAX_CONTROLLER_CANDIDATES]ControllerCandidateSnapshot = .{ControllerCandidateSnapshot{}} ** MAX_CONTROLLER_CANDIDATES,
    selected_inventory_index: u32 = ~@as(u32, 0),
    backend: r4os.abi.AudioBackend2 = .{
        .output_query = queryOutput,
        .output_select = selectOutput,
        .output_active = activeOutput,
        .idle = idlePlaybackBackend,
        .write_tracked = writePcmTracked,
        .playback = backendPlayback,
        .flow = backendFlow,
    },
    pcm_cursor: playback_cursor.Cursor = .{},
    source_flow: r4os.abi.AudioBackendFlow = .{},
    output_catalog: [32]OutputCandidate = .{OutputCandidate{}} ** 32,
    output_count: usize = 0,
    active_output_index: i32 = -1,
    output_poll_tick: u64 = 0,
    // Control alone owns codec transport and raw observations. The stream
    // owner publishes a complete checked catalog, never pending ELD bytes.
    control_snapshot: output_snapshot.Snapshot = .{},
    published_snapshot_generation: u64 = 1,
    catalog_epoch: output_snapshot.CatalogEpoch = .{},
    control_cursor: usize = 0,
    control_has_hdmi: bool = false,
    control_result_ready: bool = false,
    control_probe: eld_probe.Probe = .{},
    control_probe_generation: u64 = 0,
    control_steps: u64 = 0,
    control_continuations: u64 = 0,
    control_max_verbs: u64 = 0,
    control_lock: bool = false,
    control_pending: bool = false,
    control_wait_owner: bool = false,
    control_wait_stream: bool = false,
    control_quiescing: bool = false,
    control_io_active: bool = false,
    route_transition: bool = false,
    control_polls: u64 = 0,
    control_publications: u64 = 0,
    control_invalidations: u64 = 0,
    pcm_during_control: u64 = 0,
    refill_during_control: u64 = 0,
    refill_contended: u64 = 0,
    refill_release_wakes: u64 = 0,
    refill_waiting: bool = false,
    display_audio: ?r4os.driver_outputs.Context = null,
    display_audio_managed: bool = false,
    // Temporary 0.82.37 diagnosis: at most one ELD failure per physical pin.
    explicit_output: bool = false,
    backend_registered: bool = false,
    present: bool = false,
    stage: InitStage = .none,
    failed_stage: InitStage = .none,
    lifecycle: lifecycle.Ledger = .{},
    gcap: u16 = 0,
    version_major: u8 = 0,
    version_minor: u8 = 0,
    out_payload: u16 = 0,
    in_payload: u16 = 0,
    gctl: u32 = 0,
    intctl: u32 = 0,
    intsts: u32 = 0,
    statests: u16 = 0,
    output_stream_count: u8 = 0,
    input_stream_count: u8 = 0,
    bidi_stream_count: u8 = 0,
    serial_data_out_count: u8 = 0,
    dma_64bit_supported: bool = false,
    codec_mask: u16 = 0,
    codec_count: u8 = 0,
    discovered_codec_count: u8 = 0,
    command_count: u64 = 0,
    response_count: u64 = 0,
    unsolicited_response_count: u64 = 0,
    mismatched_response_count: u64 = 0,
    timeout_count: u64 = 0,
    reset_requested: bool = false,
    reset_done: bool = false,
    transport_ready: bool = false,
    transport_mode: TransportMode = .none,
    transport_fallback_count: u64 = 0,
    transport_error_count: u64 = 0,
    corb: r4os.abi.DmaBuffer = .{},
    rirb: r4os.abi.DmaBuffer = .{},
    corb_entries: u16 = 0,
    rirb_entries: u16 = 0,
    corb_write_pointer: u16 = 0,
    rirb_read_pointer: u16 = 0,
    codec_ready: bool = false,
    output: OutputCandidate = .{},
    output_routes: [4]OutputCandidate = .{OutputCandidate{}} ** 4,
    output_path_ok: bool = false,
    output_path_fail_count: u64 = 0,
    output_stream_id: u8 = 0,
    output_channel_id: u8 = 0,
    output_pin_control: u8 = 0,
    output_connection_index: u8 = 0xFF,
    output_connection_set: bool = false,
    output_eapd_set: bool = false,
    output_converter_unmuted: bool = false,
    output_pin_unmuted: bool = false,
    output_program_operations: u16 = 0,
    jack_sense: codec_program.JackSense = .unavailable,
    jack_poll_supported: bool = false,
    jack_next_poll_tick: u64 = 0,
    jack_poll_count: u64 = 0,
    jack_switch_count: u64 = 0,
    jack_switch_fail_count: u64 = 0,
    dma_ready: bool = false,
    stream_desc_index: u8 = 0xFF,
    stream_desc_total: u8 = 0,
    stream_desc_bidirectional: bool = false,
    stream_desc_offset: u64 = 0,
    stream_desc_base: u64 = 0,
    stream_bdl: r4os.abi.DmaBuffer = .{},
    stream_dma: r4os.abi.DmaBuffer = .{},
    position_dma: r4os.abi.DmaBuffer = .{},
    position_dma_bytes: u32 = 0,
    position_dma_entry_offset: u16 = 0,
    position_dma_enabled: bool = false,
    position_dma_degraded: bool = false,
    position_source: stream_hardware.PositionSource = .lpib,
    position_degradation: stream_hardware.PositionDegradation = .dma_unavailable,
    position_progress: stream_hardware.ProgressTracker = .{},
    position_failure_streak: u8 = 0,
    position_dma_observed: u32 = 0,
    position_source_mismatch_count: u64 = 0,
    position_dma_invalid_count: u64 = 0,
    position_lpib_invalid_count: u64 = 0,
    position_fallback_count: u64 = 0,
    position_freeze_count: u64 = 0,
    position_jump_count: u64 = 0,
    position_recovery_count: u64 = 0,
    stream_buffer_count: u8 = 0,
    stream_buffer_bytes: u32 = 0,
    stream_total_bytes: u32 = 0,
    stream_format: u16 = 0,
    periods: stream_ring.PeriodBook = .{},
    pcm_queue: stream_ring.ByteQueue = .{},
    playback_started: bool = false,
    // Empty selected HDMI output keeps its PCM clock using the owned zero
    // ring. IOCE is disabled: no periodic IRQ, refill job or user stream.
    silent_carrier: bool = false,
    carrier_starts: u64 = 0,
    carrier_entries: u64 = 0,
    carrier_resumes: u64 = 0,
    carrier_lead_periods: u64 = 0,
    carrier_ready_tick: u64 = 0,
    draining: bool = false,
    idle_close: idle_drain.State = .{},
    idle_close_result: enum { none, pending, success, failed } = .none,
    idle_close_receipt: bool = false,
    idle_close_epoch: idle_drain.Identity = .{ .output = 0, .reset = 0 },
    start_due_tick: u64 = 0,
    underrun_active: bool = false,
    reset_stream_count: u64 = 0,
    dma_fail_count: u64 = 0,
    write_count: u64 = 0,
    refill_count: u64 = 0,
    silence_refill_count: u64 = 0,
    start_count: u64 = 0,
    stop_count: u64 = 0,
    drain_count: u64 = 0,
    drain_timeout_count: u64 = 0,
    refill_timeout_count: u64 = 0,
    stream_recovery_count: u64 = 0,
    queue_overflow_count: u64 = 0,
    dropped_frame_count: u64 = 0,
    tail_padding_frames: u64 = 0,
    drain_postroll_period_count: u64 = 0,
    underrun_count: u64 = 0,
    idle_parked: bool = false,
    idle_postroll: stream_ring.IdlePostroll = .{},
    idle_stop_count: u64 = 0,
    idle_resume_count: u64 = 0,
    idle_tail_count: u64 = 0,
    tail_start_pending: bool = false,
    accepting_pcm: bool = false,
    last_pcm_tick: u64 = 0,
    poll_count: u64 = 0,
    bcis_count: u64 = 0,
    fifo_error_count: u64 = 0,
    descriptor_error_count: u64 = 0,
    empty_write_count: u64 = 0,
    error_count: u64 = 0,
    converted_frame_count: u64 = 0,
    last_result: i32 = 0,
    write_reject_logged: bool = false,
    last_source_rate: u32 = 0,
    last_source_channels: u16 = 0,
    last_source_format: u16 = 0,
    last_output_bytes: usize = 0,
    last_output_buffers: usize = 0,
    last_drain_wait_ticks: u64 = 0,
    stream_ctl_last: u32 = 0,
    stream_sts_last: u8 = 0,
    stream_lpib_last: u32 = 0,
    stream_lpib_observed: u32 = 0,
    position_observed_tick: u64 = 0,
    position_tick_valid: bool = false,
    irq_registered: bool = false,
    irq_mode: u8 = 0,
    intx_route_exact: bool = false,
    irq_routes: [IRQ_ROUTE_CAPACITY]u8 = .{0xFF} ** IRQ_ROUTE_CAPACITY,
    irq_route_count: usize = 0,
    irq_active_route: u8 = 0xFF,
    irq_count: u64 = 0,
    irq_handled: u64 = 0,
    irq_unhandled: u64 = 0,
    irq_work_submitted: u64 = 0,
    irq_work_dropped: u64 = 0,
    irq_generation: u64 = 0,
    work_pending: bool = false,
    synchronous_stop: bool = false,
    work_handles: [WORK_HANDLE_CAPACITY + 5]u32 = .{0} ** (WORK_HANDLE_CAPACITY + 5),
    completion_reap_gate: irq_recovery.ReapGate = .{},
    stream_lock: bool = false,
    recovery_latch: irq_recovery.RecoveryLatch = .{},
    shutting_down: bool = false,
    last_error: [*:0]const u8 = "none",
    last_recovery: [*:0]const u8 = "none",
    resampler_state: pcm.ResamplerState = .{},
    codecs: [MAX_CODECS]CodecInfo = .{CodecInfo{}} ** MAX_CODECS,
};

/// Copied only for an explicit diagnostic request while the stream owner is
/// held. No large codec graph, DMA storage, caller pointer or live MMIO borrow.
const CloseSnapshot = struct {
    const Codec = struct { vendor_id: u32 = 0 };
    const Held = struct {
        bits: u64,
        fn snapshot(self: *const @This()) u64 {
            return self.bits;
        }
    };
    const numeric_fields = .{
        "gcap",                     "output_stream_count",        "input_stream_count",        "bidi_stream_count",       "stream_format",
        "selected_inventory_index", "controller_candidate_count", "controller_rejected_count", "irq_mode",                "position_source_mismatch_count",
        "position_fallback_count",  "write_count",                "underrun_count",            "position_recovery_count", "stream_recovery_count",
        "drain_timeout_count",      "idle_stop_count",            "idle_resume_count",         "idle_tail_count",         "tail_padding_frames",
        "dropped_frame_count",      "carrier_starts",             "carrier_entries",           "carrier_resumes",         "carrier_lead_periods",
    };
    const atomic_fields = .{
        "control_polls",         "control_publications", "control_invalidations", "pcm_during_control",
        "refill_during_control", "refill_contended",     "refill_release_wakes",  "control_steps",
        "control_continuations", "control_max_verbs",    "fifo_error_count",      "descriptor_error_count",
        "timeout_count",         "irq_work_dropped",     "irq_count",             "irq_work_submitted",
    };
    stage: @FieldType(State, "stage"),
    info: r4os.abi.PciDeviceInfo,
    transport_mode: @FieldType(State, "transport_mode"),
    position_source: @FieldType(State, "position_source"),
    position_dma_enabled: bool,
    position_dma_degraded: bool,
    silent_carrier: bool,
    output: struct { codec: u8, afg: u8, pin: u8, converter: u8, role: codec_program.PinRole },
    codecs: [MAX_CODECS]Codec = .{Codec{}} ** MAX_CODECS,
    controller_candidates: [MAX_CONTROLLER_CANDIDATES]ControllerCandidateSnapshot,
    lifecycle: Held,
    carrier_control: u32,
    gcap: u64 = 0,
    output_stream_count: u64 = 0,
    input_stream_count: u64 = 0,
    bidi_stream_count: u64 = 0,
    stream_format: u64 = 0,
    selected_inventory_index: u64 = 0,
    controller_candidate_count: u64 = 0,
    controller_rejected_count: u64 = 0,
    irq_mode: u64 = 0,
    position_source_mismatch_count: u64 = 0,
    position_fallback_count: u64 = 0,
    write_count: u64 = 0,
    underrun_count: u64 = 0,
    position_recovery_count: u64 = 0,
    stream_recovery_count: u64 = 0,
    drain_timeout_count: u64 = 0,
    idle_stop_count: u64 = 0,
    idle_resume_count: u64 = 0,
    idle_tail_count: u64 = 0,
    tail_padding_frames: u64 = 0,
    dropped_frame_count: u64 = 0,
    carrier_starts: u64 = 0,
    carrier_entries: u64 = 0,
    carrier_resumes: u64 = 0,
    carrier_lead_periods: u64 = 0,
    control_polls: u64 = 0,
    control_publications: u64 = 0,
    control_invalidations: u64 = 0,
    pcm_during_control: u64 = 0,
    refill_during_control: u64 = 0,
    refill_contended: u64 = 0,
    refill_release_wakes: u64 = 0,
    control_steps: u64 = 0,
    control_continuations: u64 = 0,
    control_max_verbs: u64 = 0,
    fifo_error_count: u64 = 0,
    descriptor_error_count: u64 = 0,
    timeout_count: u64 = 0,
    irq_work_dropped: u64 = 0,
    irq_count: u64 = 0,
    irq_work_submitted: u64 = 0,

    fn capture(state: *const State, control: u32) CloseSnapshot {
        var copy = CloseSnapshot{
            .stage = state.stage,
            .info = state.info,
            .transport_mode = state.transport_mode,
            .position_source = state.position_source,
            .position_dma_enabled = state.position_dma_enabled,
            .position_dma_degraded = state.position_dma_degraded,
            .silent_carrier = @atomicLoad(bool, &state.silent_carrier, .acquire),
            .output = .{ .codec = state.output.codec, .afg = state.output.afg, .pin = state.output.pin, .converter = state.output.converter, .role = state.output.role },
            .controller_candidates = state.controller_candidates,
            .lifecycle = .{ .bits = state.lifecycle.snapshot() },
            .carrier_control = control,
        };
        if (state.output.codec < copy.codecs.len) copy.codecs[state.output.codec].vendor_id = state.codecs[state.output.codec].vendor_id;
        inline for (numeric_fields) |field| @field(copy, field) = @field(state, field);
        inline for (atomic_fields) |field| @field(copy, field) = @atomicLoad(u64, &@field(state, field), .acquire);
        return copy;
    }
};
comptime {
    if (@sizeOf(CloseSnapshot) > 2048) @compileError("HDA detail snapshot must remain small");
}

var diagnostic_owner: close_diagnostics.Owner = .{};
var controllers: [MAX_CONTROLLER_CANDIDATES]State = .{State{}} ** MAX_CONTROLLER_CANDIDATES;
var controller_count: usize = 0;

// 0.56.40: hz-neutrale Laufzeit-Umrechnung (R4D kennt DEFAULT_HZ nicht
// comptime; timerFrequency liefert die echte Tickrate).
fn msTicks(ctx: *const r4os.r4dev.DriverContext2, ms: u64) u64 {
    const freq = @as(u64, ctx.timerFrequency());
    if (freq == 0) return @max(1, ms / 10);
    return @max(1, (ms * freq) / 1000);
}

export fn hda_init(api: *const r4os.abi.DriverApi2) callconv(.c) i32 {
    const ctx = r4os.r4dev.DriverContext2.init(api);
    if (!ctx.requires(.{ "alloc_dma_region_constrained", "driver_completion_release", "driver_completion_status", "driver_completion_wait", "driver_work_cancel", "driver_work_submit", "driver_work_submit_request", "free_dma_region", "get_option", "irq_register", "irq_unregister", "pci_device_count", "pci_disable_msi", "pci_enable_bus_master", "pci_enable_msi", "pci_find_by_class", "pci_map_bar", "pci_read_config32", "pci_write_config32", "register_audio_output_backend", "tick_count", "timer_frequency", "unregister_audio_backend", "wait_ticks" })) return -10;
    diagnostic_owner.configure(optionEnabled(&ctx, "details"));
    controller_count = 0;
    var start: u32 = 0;
    var ready: usize = 0;
    while (start < ctx.pciDeviceCount()) {
        var info: r4os.abi.PciDeviceInfo = .{};
        const found = ctx.pciFindByClass(CLASS_MULTIMEDIA, SUBCLASS_HDA, start, &info);
        if (found < 0) break;
        start = @as(u32, @intCast(found)) + 1;
        if (controller_count == controllers.len) {
            ctx.logWarn("HDA.R4D controller capacity reached");
            break;
        }
        const state = &controllers[controller_count];
        controller_count += 1;
        if (initController(state, api, info, @intCast(found)) == 0) {
            ready += 1;
        } else if (!shutdownHardware(state, &ctx)) {
            ctx.logError("HDA.R4D failed controller retains teardown resources");
            return -11;
        }
    }
    if (ready != 0) ctx.logInfo(if (diagnostic_owner.enabled()) "HDA.DIAG mode=details-requested" else "HDA.DIAG mode=details-off");
    return if (ready != 0) 0 else -1;
}

export fn hda_shutdown() callconv(.c) i32 {
    var success = true;
    for (controllers[0..controller_count]) |*state| {
        const ctx = context(state);
        if (!shutdownHardware(state, &ctx)) {
            success = false;
            continue;
        }
        if (!unregisterPlaybackBackend(state, &ctx)) success = false;
    }
    if (success and controller_count != 0) {
        const ctx = context(&controllers[0]);
        if (!diagnostic_owner.close(&ctx)) success = false;
    }
    if (success) controller_count = 0;
    return if (success) 0 else -1;
}

fn initController(state: *State, api: *const r4os.abi.DriverApi2, info: r4os.abi.PciDeviceInfo, inventory_index: u32) i32 {
    state.* = .{ .api = api };
    state.selected_inventory_index = inventory_index;
    var name_len: usize = 0;
    appendText(&state.backend_name, &name_len, "HDA-");
    appendHex(&state.backend_name, &name_len, info.bus, 2);
    appendHex(&state.backend_name, &name_len, info.device, 2);
    appendHex(&state.backend_name, &name_len, info.function, 1);
    state.backend_name[name_len] = 0;
    var ctx = context(state);
    ctx.logInfo("HDA.R4D init");
    if (!ctx.apiCompatible()) {
        ctx.logError("HDA.R4D driver api mismatch");
        return -10;
    }
    if (ctx.graphicsOutputs()) |outputs| if (outputs.supportsAudio()) {
        state.display_audio = outputs;
    };

    if (!initializeControllerCandidate(state, &ctx, info)) {
        ctx.logError("HDA.R4D controller initialization failed");
        if (state.failed_stage == .none) failStage(state, .pci);
        logInitFailure(state, &ctx, state.failed_stage);
        return initFailureCode(state.failed_stage);
    }

    state.stage = .route;
    if (state.output.found and !configureOutputPath(state, &ctx)) {
        ctx.logError("HDA.R4D output path setup failed");
        failStage(state, .route);
        logInitFailure(state, &ctx, state.failed_stage);
        _ = shutdownHardware(state, &ctx);
        return -7;
    }
    if (state.output.found) state.lifecycle.acquireAtomic(.route);

    state.stage = .stream_dma;
    if (!setupStreamDma(state, &ctx)) {
        ctx.logError("HDA.R4D stream DMA setup failed");
        failStage(state, .stream_dma);
        logInitFailure(state, &ctx, state.failed_stage);
        _ = shutdownHardware(state, &ctx);
        return -8;
    }

    state.stage = .irq;
    if (!setupInterrupts(state, &ctx)) {
        ctx.logError("HDA.R4D interrupt setup failed");
        failStage(state, .irq);
        logInitFailure(state, &ctx, state.failed_stage);
        _ = shutdownHardware(state, &ctx);
        return -9;
    }

    @atomicStore(bool, &state.present, true, .release);
    state.stage = .backend;
    if (!registerPlaybackBackend(state, &ctx)) {
        ctx.logError("HDA.R4D audio backend register failed");
        failStage(state, .backend);
        logInitFailure(state, &ctx, state.failed_stage);
        _ = shutdownHardware(state, &ctx);
        return -10;
    }

    state.stage = .ready;
    @atomicStore(bool, &state.initialized, true, .release);
    captureControllerEvidence(state);
    logPlaybackReady(state, &ctx);
    logDiagnosticCore(state, &ctx);
    logDiagnosticRuntime(state, &ctx, "ready");
    return 0;
}

fn initializeControllerCandidate(state: *State, ctx: *const r4os.r4dev.DriverContext2, info: r4os.abi.PciDeviceInfo) bool {
    state.stage = .pci;
    state.info = info;
    logDevice(ctx, info);
    if (ctx.pciEnableBusMaster(info, r4os.abi.pci_enable_memory_space) != 0) {
        failStage(state, .pci);
        return false;
    }
    state.lifecycle.acquireAtomic(.pci);

    state.stage = .mmio;
    if (ctx.pciMapBar(info, 0, 4096, 0, &state.mmio) != 0 or state.mmio.virt_addr == 0) {
        failStage(state, .mmio);
        return false;
    }
    state.lifecycle.acquireAtomic(.mmio);
    readGlobalRegisters(state);
    logMmio(state, ctx);

    state.stage = .reset;
    state.reset_requested = true;
    if (!resetController(state, ctx)) {
        failStage(state, .reset);
        return false;
    }
    state.reset_done = true;
    state.lifecycle.acquireAtomic(.reset);

    state.stage = .transport;
    const pci_coherency = CoherencyIo{ .ctx = ctx, .info = info };
    if (!state.coherency.enable(info.vendor_id, &pci_coherency)) {
        ctx.logError("HDA.R4D DMA coherency setup failed");
        failStage(state, .transport);
        return false;
    }
    logCoherency(state, ctx, "ready");
    if (!setupCommandTransport(state, ctx)) {
        failStage(state, .transport);
        return false;
    }
    state.lifecycle.acquireAtomic(.transport);

    state.stage = .discovery;
    if (!discoverCodecs(state, ctx)) {
        failStage(state, .discovery);
        return false;
    }
    state.lifecycle.acquireAtomic(.discovery);
    chooseOutputCandidate(state, ctx);
    return true;
}

fn collectControllerEvidence(state: *State, inventory_index: u32) controller_policy.Evidence {
    var outputs: u16 = 0;
    var analog: u16 = 0;
    var digital: u16 = 0;
    var address: usize = 0;
    while (address < state.codecs.len) : (address += 1) {
        const info = &state.codecs[address];
        if (!info.present) continue;
        outputs +|= info.output_count;
        analog +|= info.analog_output_pin_count;
        digital +|= info.digital_output_pin_count;
    }
    return .{
        .inventory_index = inventory_index,
        .transport_ready = state.transport_ready,
        .discovery_complete = state.codec_ready and state.discovered_codec_count == state.codec_count,
        .codec_count = state.discovered_codec_count,
        .output_converters = outputs,
        .analog_output_pins = analog,
        .digital_output_pins = digital,
        .route_ready = state.output.found,
        .connected_hdmi = state.output.found and state.output.role == .hdmi and state.output.sink.availability == .ready,
    };
}

const CoherencyIo = struct {
    ctx: *const r4os.r4dev.DriverContext2,
    info: r4os.abi.PciDeviceInfo,

    pub fn read(self: *const CoherencyIo, offset: u16) u32 {
        return self.ctx.pciReadConfig32(self.info, offset);
    }

    pub fn write(self: *const CoherencyIo, offset: u16, value: u32) bool {
        return self.ctx.pciWriteConfig32(self.info, offset, value) == 0;
    }
};

fn logCoherency(state: *State, ctx: *const r4os.r4dev.DriverContext2, phase: []const u8) void {
    const original = state.coherency.original orelse return;
    const observed = state.coherency.observed orelse return;
    var line: [240:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.COH ");
    appendText(&line, &len, phase);
    appendText(&line, &len, " pci=");
    appendDec(&line, &len, state.info.bus);
    appendText(&line, &len, ":");
    appendDec(&line, &len, state.info.device);
    appendText(&line, &len, ".");
    appendDec(&line, &len, state.info.function);
    appendText(&line, &len, " cfg=");
    appendHex(&line, &len, state.coherency.offset, 4);
    appendText(&line, &len, " before=");
    appendHex(&line, &len, original, 8);
    appendText(&line, &len, " after=");
    appendHex(&line, &len, observed, 8);
    logLine(ctx, &line, len);
}

fn cleanupControllerCandidate(state: *State, ctx: *const r4os.r4dev.DriverContext2, restore_command: bool) bool {
    if (state.mmio.virt_addr != 0) write32(mmioBase(state) + REG_INTCTL, 0);
    if (!shutdownCommandTransport(state, ctx)) return false;
    const pci_coherency = CoherencyIo{ .ctx = ctx, .info = state.info };
    if (!state.coherency.restore(&pci_coherency)) {
        ctx.logWarn("HDA.R4D DMA coherency restore unconfirmed");
        return false;
    }
    logCoherency(state, ctx, "restored");
    state.codec_ready = false;
    _ = state.lifecycle.releaseAtomic(.discovery);
    state.reset_done = false;
    state.reset_requested = false;
    _ = state.lifecycle.releaseAtomic(.reset);
    if (restore_command and state.info.vendor_id != 0) {
        // Writing zeroes to the W1C status half avoids echoing a PCI status
        // snapshot while restoring only the original Command word.
        _ = ctx.pciWriteConfig32(state.info, 0x04, @as(u32, state.info.command));
    }
    state.mmio = .{};
    _ = state.lifecycle.releaseAtomic(.mmio);
    state.info = .{};
    _ = state.lifecycle.releaseAtomic(.pci);
    return true;
}

fn clearControllerCandidateState(state: *State) void {
    std.debug.assert(!state.coherency.restore_pending);
    state.coherency = .{};
    state.info = .{};
    state.mmio = .{};
    state.stage = .none;
    state.failed_stage = .none;
    state.lifecycle.reset();
    state.gcap = 0;
    state.version_major = 0;
    state.version_minor = 0;
    state.out_payload = 0;
    state.in_payload = 0;
    state.gctl = 0;
    state.intctl = 0;
    state.intsts = 0;
    state.statests = 0;
    state.output_stream_count = 0;
    state.input_stream_count = 0;
    state.bidi_stream_count = 0;
    state.serial_data_out_count = 0;
    state.dma_64bit_supported = false;
    state.codec_mask = 0;
    state.codec_count = 0;
    state.discovered_codec_count = 0;
    @atomicStore(u64, &state.command_count, 0, .release);
    @atomicStore(u64, &state.response_count, 0, .release);
    @atomicStore(u64, &state.unsolicited_response_count, 0, .release);
    @atomicStore(u64, &state.mismatched_response_count, 0, .release);
    @atomicStore(u64, &state.timeout_count, 0, .release);
    state.reset_requested = false;
    state.reset_done = false;
    state.transport_ready = false;
    state.transport_mode = .none;
    @atomicStore(u64, &state.transport_fallback_count, 0, .release);
    @atomicStore(u64, &state.transport_error_count, 0, .release);
    state.corb = .{};
    state.rirb = .{};
    state.corb_entries = 0;
    state.rirb_entries = 0;
    state.corb_write_pointer = 0;
    state.rirb_read_pointer = 0;
    state.codec_ready = false;
    state.output = .{};
    state.output_routes = .{OutputCandidate{}} ** 4;
    state.jack_sense = .unavailable;
    state.jack_poll_supported = false;
    state.jack_next_poll_tick = 0;
    state.jack_poll_count = 0;
    state.jack_switch_count = 0;
    state.jack_switch_fail_count = 0;
    clearCodecInfo(state);
    clearOutputPath(state);
}

fn readGlobalRegisters(state: *State) void {
    const base = mmioBase(state);
    state.gcap = read16(base + REG_GCAP);
    state.version_minor = read8(base + REG_VMIN);
    state.version_major = read8(base + REG_VMAJ);
    state.out_payload = read16(base + REG_OUTPAY);
    state.in_payload = read16(base + REG_INPAY);
    state.gctl = read32(base + REG_GCTL);
    state.intctl = read32(base + REG_INTCTL);
    state.intsts = read32(base + REG_INTSTS);
    state.statests = read16(base + REG_STATESTS);
    decodeCapabilities(state);
}

fn decodeCapabilities(state: *State) void {
    state.output_stream_count = @truncate((state.gcap >> 12) & 0x0F);
    state.input_stream_count = @truncate((state.gcap >> 8) & 0x0F);
    state.bidi_stream_count = @truncate((state.gcap >> 3) & 0x1F);
    state.serial_data_out_count = switch ((state.gcap >> 1) & 0x03) {
        0 => 1,
        1 => 2,
        2 => 4,
        else => 0,
    };
    state.dma_64bit_supported = (state.gcap & 0x0001) != 0;
    state.codec_mask = state.statests & 0x7FFF;
    state.codec_count = countBits16(state.codec_mask);
}

fn resetController(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    const base = mmioBase(state);
    ctx.logInfo("HDA.R4D reset controller");
    write32(base + REG_INTCTL, 0);
    write8(base + REG_RIRBCTL, 0);
    write8(base + REG_CORBCTL, 0);
    write32(base + REG_DPLBASE, 0);
    write32(base + REG_DPUBASE, 0);
    if (!wait8ClearTimed(ctx, base + REG_RIRBCTL, RIRBCTL_DMA_ENABLE, COMMAND_DMA_STOP_TIMEOUT_MS) or
        !wait8ClearTimed(ctx, base + REG_CORBCTL, CORBCTL_RUN, COMMAND_DMA_STOP_TIMEOUT_MS))
    {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return false;
    }
    write32(base + REG_GCTL, read32(base + REG_GCTL) & ~GCTL_CRST);
    if (!wait32ClearTimed(ctx, base + REG_GCTL, GCTL_CRST, RESET_TIMEOUT_MS)) {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return false;
    }
    // HDA 1.0a requires CRST low for at least 100 microseconds.  One R4OS
    // timer tick is a conservative host-independent lower bound.
    ctx.waitTicks(1);
    write32(base + REG_GCTL, read32(base + REG_GCTL) | GCTL_CRST);
    if (!wait32SetTimed(ctx, base + REG_GCTL, GCTL_CRST, RESET_TIMEOUT_MS)) {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return false;
    }
    write32(base + REG_INTCTL, 0);

    const start = ctx.tickCount();
    const span = msTicks(ctx, CODEC_WAKE_TIMEOUT_MS);
    var codec_mask: u16 = 0;
    var wake_steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(span +| 8, .task);
    while (true) {
        codec_mask = read16(base + REG_STATESTS) & 0x7FFF;
        if (codec_mask != 0) break;
        if (wake_steps.step(null, false) != .proceed or controller_reset.expired(start, ctx.tickCount(), span)) break;
        ctx.waitTicks(1);
    }
    state.gctl = read32(base + REG_GCTL);
    state.statests = codec_mask;
    state.codec_mask = codec_mask;
    state.codec_count = countBits16(codec_mask);
    if (codec_mask == 0) {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        ctx.logError("HDA.R4D STATESTS codec wake timeout");
        return false;
    }
    write16(base + REG_STATESTS, codec_mask);
    return true;
}

fn setupCommandTransport(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    if (state.codec_mask == 0) {
        ctx.logWarn("HDA.R4D no codecs in STATESTS");
        return false;
    }
    const codec = firstCodecAddress(state) orelse return false;
    var corb_ready = false;
    if (!optionDisabled(ctx, "corb")) {
        if (setupCorbRirb(state, ctx)) {
            if (sendCorbVerb(state, makeVerb(codec, 0, 0xF00, PARAM_VENDOR_ID))) |response| {
                state.transport_ready = true;
                corb_ready = true;
                logTransport(state, ctx, codec, response);
                return true;
            }
            _ = @atomicRmw(u64, &state.transport_error_count, .Add, 1, .monotonic);
        }
        if (!shutdownCommandTransport(state, ctx)) return false;
    }

    const immediate_enabled = optionEnabled(ctx, "immediate");
    if (!command_ring.useImmediateFallback(corb_ready, immediate_enabled)) {
        ctx.logError("HDA.R4D CORB/RIRB unavailable; Immediate fallback not enabled");
        return false;
    }
    _ = @atomicRmw(u64, &state.transport_fallback_count, .Add, 1, .monotonic);
    ctx.logWarn("HDA.R4D using explicitly enabled Immediate fallback");
    if (setupImmediateTransport(state, ctx, codec)) |response| {
        state.transport_ready = true;
        logTransport(state, ctx, codec, response);
        return true;
    }
    _ = @atomicRmw(u64, &state.transport_error_count, .Add, 1, .monotonic);
    return false;
}

fn setupCorbRirb(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    const base = mmioBase(state);
    write8(base + REG_RIRBCTL, 0);
    write8(base + REG_CORBCTL, 0);
    if (!wait8ClearTimed(ctx, base + REG_RIRBCTL, RIRBCTL_DMA_ENABLE, COMMAND_DMA_STOP_TIMEOUT_MS) or
        !wait8ClearTimed(ctx, base + REG_CORBCTL, CORBCTL_RUN, COMMAND_DMA_STOP_TIMEOUT_MS))
    {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return false;
    }

    const corb_size = command_ring.chooseSize(read8(base + REG_CORBSIZE)) orelse return false;
    const rirb_size = command_ring.chooseSize(read8(base + REG_RIRBSIZE)) orelse return false;
    write8(base + REG_CORBSIZE, corb_size.selector);
    write8(base + REG_RIRBSIZE, rirb_size.selector);
    if ((read8(base + REG_CORBSIZE) & 0x03) != corb_size.selector or
        (read8(base + REG_RIRBSIZE) & 0x03) != rirb_size.selector)
    {
        return false;
    }

    const max_phys_addr: u64 = if (state.dma_64bit_supported) ~@as(u64, 0) else 0xFFFF_FFFF;
    const corb_bytes: u32 = @intCast(@as(usize, corb_size.entries) * @sizeOf(u32));
    const rirb_bytes: u32 = @intCast(@as(usize, rirb_size.entries) * @sizeOf(RirbEntry));
    if (ctx.allocDmaRegionConstrained(corb_bytes, 128, max_phys_addr, &state.corb) != 0 or
        state.corb.phys_addr == 0 or state.corb.virt_addr == 0)
    {
        return false;
    }
    if (ctx.allocDmaRegionConstrained(rirb_bytes, 128, max_phys_addr, &state.rirb) != 0 or
        state.rirb.phys_addr == 0 or state.rirb.virt_addr == 0)
    {
        ctx.freeDmaRegion(&state.corb);
        state.corb = .{};
        return false;
    }
    state.corb_entries = corb_size.entries;
    state.rirb_entries = rirb_size.entries;
    state.corb_write_pointer = 0;
    state.rirb_read_pointer = 0;

    const corb_memory: [*]u8 = @ptrFromInt(state.corb.virt_addr);
    const rirb_memory: [*]u8 = @ptrFromInt(state.rirb.virt_addr);
    @memset(corb_memory[0..corb_bytes], 0);
    @memset(rirb_memory[0..rirb_bytes], 0);
    write32(base + REG_CORBLBASE, @truncate(state.corb.phys_addr));
    write32(base + REG_CORBUBASE, @truncate(state.corb.phys_addr >> 32));
    write32(base + REG_RIRBLBASE, @truncate(state.rirb.phys_addr));
    write32(base + REG_RIRBUBASE, @truncate(state.rirb.phys_addr >> 32));

    write16(base + REG_CORBWP, 0);
    write16(base + REG_CORBRP, CORBRP_RESET);
    if ((read16(base + REG_CORBRP) & CORBRP_RESET) != 0) write16(base + REG_CORBRP, 0);
    if (!wait16ClearTimed(ctx, base + REG_CORBRP, CORBRP_RESET, COMMAND_TIMEOUT_MS)) {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return false;
    }
    write16(base + REG_RIRBWP, RIRBWP_RESET);
    if (!wait16ValueTimed(ctx, base + REG_RIRBWP, 0x00FF, 0, COMMAND_TIMEOUT_MS)) {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return false;
    }
    write16(base + REG_RINTCNT, 1);
    write8(base + REG_CORBSTS, CORBSTS_MEMORY_ERROR);
    write8(base + REG_RIRBSTS, RIRBSTS_CLEAR);
    dmaBarrier();
    // RINTCNT=1 requires a response status transition for each command.  GIE
    // remains clear during discovery, so enabling the RIRB response cause
    // creates a pollable W1C handshake without dispatching an IRQ.
    write8(base + REG_RIRBCTL, RIRBCTL_DMA_ENABLE | RIRBCTL_RESPONSE_ENABLE);
    write8(base + REG_CORBCTL, CORBCTL_RUN);
    if (!wait8SetTimed(ctx, base + REG_RIRBCTL, RIRBCTL_DMA_ENABLE, COMMAND_TIMEOUT_MS) or
        !wait8SetTimed(ctx, base + REG_CORBCTL, CORBCTL_RUN, COMMAND_TIMEOUT_MS))
    {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return false;
    }
    state.transport_mode = .corb_rirb;
    return true;
}

fn setupImmediateTransport(state: *State, ctx: *const r4os.r4dev.DriverContext2, codec: u8) ?u32 {
    state.transport_mode = .immediate;
    return sendImmediateVerb(state, ctx, makeVerb(codec, 0, 0xF00, PARAM_VENDOR_ID));
}

fn shutdownCommandTransport(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    if (state.mmio.virt_addr != 0) {
        const base = mmioBase(state);
        write8(base + REG_RIRBCTL, 0);
        write8(base + REG_CORBCTL, 0);
        if (!wait8ClearTimed(ctx, base + REG_RIRBCTL, RIRBCTL_DMA_ENABLE, COMMAND_DMA_STOP_TIMEOUT_MS) or
            !wait8ClearTimed(ctx, base + REG_CORBCTL, CORBCTL_RUN, COMMAND_DMA_STOP_TIMEOUT_MS))
        {
            _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
            return false;
        }
        write8(base + REG_CORBSTS, CORBSTS_MEMORY_ERROR);
        write8(base + REG_RIRBSTS, RIRBSTS_CLEAR);
    }
    if (state.rirb.phys_addr != 0) ctx.freeDmaRegion(&state.rirb);
    if (state.corb.phys_addr != 0) ctx.freeDmaRegion(&state.corb);
    state.rirb = .{};
    state.corb = .{};
    state.corb_entries = 0;
    state.rirb_entries = 0;
    state.corb_write_pointer = 0;
    state.rirb_read_pointer = 0;
    state.transport_mode = .none;
    state.transport_ready = false;
    _ = state.lifecycle.releaseAtomic(.transport);
    return true;
}

fn discoverCodecs(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    clearCodecInfo(state);
    var complete = true;
    var any = false;
    var addr: u8 = 0;
    while (addr < 15) : (addr += 1) {
        if ((state.codec_mask & (@as(u16, 1) << @intCast(addr))) == 0) continue;
        if (discoverCodec(state, ctx, addr)) {
            state.discovered_codec_count +%= 1;
            any = true;
        } else {
            complete = false;
            state.last_error = "codec discovery incomplete";
        }
    }
    state.codec_ready = any and complete and state.discovered_codec_count == state.codec_count;
    return state.codec_ready;
}

fn discoverCodec(state: *State, ctx: *const r4os.r4dev.DriverContext2, addr: u8) bool {
    const info = &state.codecs[@intCast(addr)];
    info.* = .{};
    info.present = true;
    info.address = addr;
    info.vendor_id = getParameter(state, addr, 0, PARAM_VENDOR_ID) orelse return false;
    info.revision_id = getParameter(state, addr, 0, PARAM_REVISION_ID) orelse return false;
    const root_nodes = getParameter(state, addr, 0, PARAM_SUB_NODE_COUNT) orelse return false;
    info.root_start = subNodeStart(root_nodes);
    info.root_count = subNodeCount(root_nodes);
    if (!nodeRangeValid(info.root_start, info.root_count)) return false;

    var node_offset: u16 = 0;
    while (node_offset < info.root_count) : (node_offset += 1) {
        const fg_node: u8 = @intCast(@as(u16, info.root_start) + node_offset);
        const fg_type_raw = getParameter(state, addr, fg_node, PARAM_FUNCTION_GROUP_TYPE) orelse return false;
        const fg_type: u8 = @truncate(fg_type_raw & 0xFF);
        if ((fg_type & 0x7F) != FUNCTION_GROUP_AUDIO) continue;

        if (!codec_inventory.appendAudioFunctionGroup(&info.afg_nodes, &info.afg_count, fg_node)) return false;
        if (info.afg_node == 0) info.afg_node = fg_node;
        info.afgs[fg_node] = .{
            .present = true,
            .node = fg_node,
            .pcm_caps = getParameter(state, addr, fg_node, PARAM_PCM_SIZE_RATE) orelse return false,
            .stream_caps = getParameter(state, addr, fg_node, PARAM_STREAM_FORMATS) orelse return false,
            .amp_in_caps = getParameter(state, addr, fg_node, PARAM_AMP_IN_CAPS) orelse return false,
            .amp_out_caps = getParameter(state, addr, fg_node, PARAM_AMP_OUT_CAPS) orelse return false,
            .power_caps = getParameter(state, addr, fg_node, PARAM_POWER_STATES) orelse return false,
        };
        const widget_nodes = getParameter(state, addr, fg_node, PARAM_SUB_NODE_COUNT) orelse return false;
        if (!discoverWidgets(state, addr, fg_node, widget_nodes, info)) return false;
    }

    if (!discoverWidgetConnections(state, addr, info)) return false;
    logCodecInfo(ctx, info);
    return true;
}

fn discoverWidgets(state: *State, addr: u8, afg_node: u8, nodes: u32, info: *CodecInfo) bool {
    const start = subNodeStart(nodes);
    const count = subNodeCount(nodes);
    if (!nodeRangeValid(start, count)) return false;
    var offset: u16 = 0;
    while (offset < count) : (offset += 1) {
        const node: u8 = @intCast(@as(u16, start) + offset);
        const index: usize = node;
        if (info.widgets[index].present) return false;
        const caps = getParameter(state, addr, node, PARAM_AUDIO_WIDGET_CAPS) orelse return false;
        const kind: u8 = @truncate((caps >> 20) & 0x0F);
        info.widgets[index] = .{
            .present = true,
            .node = node,
            .afg_node = afg_node,
            .kind = kind,
            .caps = caps,
        };
        if (!info.topology.setNode(node, afg_node, kind, caps)) return false;
        const afg = info.afgs[afg_node];
        if ((caps & WIDGET_CAP_IN_AMP) != 0) {
            info.widgets[index].amp_in_caps = if ((caps & WIDGET_CAP_AMP_OVERRIDE) != 0)
                getParameter(state, addr, node, PARAM_AMP_IN_CAPS) orelse return false
            else
                afg.amp_in_caps;
        }
        if ((caps & WIDGET_CAP_OUT_AMP) != 0) {
            info.widgets[index].amp_out_caps = if ((caps & WIDGET_CAP_AMP_OVERRIDE) != 0)
                getParameter(state, addr, node, PARAM_AMP_OUT_CAPS) orelse return false
            else
                afg.amp_out_caps;
        }
        if ((caps & WIDGET_CAP_POWER) != 0) {
            info.widgets[index].power_caps = getParameter(state, addr, node, PARAM_POWER_STATES) orelse return false;
        }
        if (kind == WIDGET_PIN_COMPLEX) {
            info.widgets[index].pin_caps = getParameter(state, addr, node, PARAM_PIN_CAPS) orelse return false;
            info.widgets[index].pin_config = getPinConfig(state, addr, node) orelse return false;
            info.pin_count += 1;
            if ((info.widgets[index].pin_caps & PIN_CAP_OUTPUT) != 0 and pinIsConnected(info.widgets[index].pin_config)) {
                const device = pinDefaultDevice(info.widgets[index].pin_config);
                if (isAnalogOutputDevice(device)) info.analog_output_pin_count += 1;
                if (isDigitalOutputDevice(device)) info.digital_output_pin_count += 1;
            }
        } else if (kind == WIDGET_AUDIO_OUTPUT) {
            info.widgets[index].pcm_caps = if ((caps & WIDGET_CAP_FORMAT_OVERRIDE) != 0)
                getParameter(state, addr, node, PARAM_PCM_SIZE_RATE) orelse return false
            else
                afg.pcm_caps;
            info.widgets[index].stream_caps = if ((caps & WIDGET_CAP_FORMAT_OVERRIDE) != 0)
                getParameter(state, addr, node, PARAM_STREAM_FORMATS) orelse return false
            else
                afg.stream_caps;
            info.output_count += 1;
        } else if (kind == WIDGET_AUDIO_MIXER) {
            info.mixer_count += 1;
        } else if (kind == WIDGET_AUDIO_SELECTOR) {
            info.selector_count += 1;
        }
        info.discovered_widgets += 1;
    }
    return true;
}

fn discoverWidgetConnections(state: *State, addr: u8, info: *CodecInfo) bool {
    var node_index: usize = 0;
    while (node_index < info.widgets.len) : (node_index += 1) {
        const widget = info.widgets[node_index];
        if (!widget.present or (widget.caps & WIDGET_CAP_CONNECTION_LIST) == 0) continue;
        const list_info = getParameter(state, addr, widget.node, PARAM_CONNECTION_LIST_LENGTH) orelse return false;
        const count: usize = @intCast(list_info & 0x7f);
        const long_form = (list_info & 0x80) != 0;
        var encoded = [_]u16{0} ** 127;
        var cached_offset: u8 = 0xff;
        var cached_block: u32 = 0;
        var index: usize = 0;
        while (index < count) : (index += 1) {
            const aligned: u8 = if (long_form)
                @intCast(index & ~@as(usize, 1))
            else
                @intCast(index & ~@as(usize, 3));
            if (aligned != cached_offset) {
                cached_block = sendVerb(state, makeVerb(addr, widget.node, 0xF02, aligned)) orelse return false;
                cached_offset = aligned;
            }
            const shift: u5 = if (long_form)
                @intCast((index & 1) * 16)
            else
                @intCast((index & 3) * 8);
            encoded[index] = if (long_form)
                @truncate((cached_block >> shift) & 0xffff)
            else
                @truncate((cached_block >> shift) & 0xff);
        }
        if (!info.topology.addEncodedConnectionList(widget.node, long_form, encoded[0..count])) return false;
    }
    return true;
}

fn chooseOutputCandidate(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    state.output = .{};
    state.output_routes = .{OutputCandidate{}} ** 4;
    state.output_count = 0;
    var codec_index: usize = 0;
    while (codec_index < state.codecs.len) : (codec_index += 1) {
        const info = &state.codecs[codec_index];
        if (!info.present) continue;
        var pin_index: usize = 0;
        while (pin_index < info.widgets.len) : (pin_index += 1) {
            const pin = info.widgets[pin_index];
            if (!pin.present or pin.kind != WIDGET_PIN_COMPLEX or
                (pin.pin_caps & PIN_CAP_OUTPUT) == 0 or (pin.caps & WIDGET_CAP_STEREO) == 0) continue;
            const digital = hdmi.isDisplayPin(pin.caps, pin.pin_caps);
            const role: codec_program.PinRole = if (digital) .hdmi else codec_program.pinRole(pin.pin_config) orelse continue;
            const sink = if (digital) readHdmiSink(state, ctx, info.address, pin.node) else hdmi.Sink{};
            if (digital) logHdmiSink(state, ctx, info.address, pin.node, sink);
            var allowed_converters = [_]bool{false} ** MAX_CODEC_NODES;
            var output_index: usize = 0;
            while (output_index < info.widgets.len) : (output_index += 1) {
                const output = info.widgets[output_index];
                allowed_converters[output_index] = output.present and output.afg_node == pin.afg_node and
                    output.kind == WIDGET_AUDIO_OUTPUT and
                    codec_program.supportsOutputFormat(output.caps, output.pcm_caps, output.stream_caps, digital);
            }
            const route = info.topology.findOutputRouteWithConverters(pin.node, &allowed_converters, digital) orelse continue;
            if (route.count > codec_program.max_route_nodes) continue;
            const converter = route.converter();
            const converter_widget = info.widgets[converter];
            if (!codec_program.supportsOutputFormat(converter_widget.caps, converter_widget.pcm_caps, converter_widget.stream_caps, digital)) continue;
            const candidate = OutputCandidate{
                .found = true,
                .codec = info.address,
                .afg = pin.afg_node,
                .converter = converter,
                .converter_caps = converter_widget.caps,
                .pin = pin.node,
                .pin_widget_caps = pin.caps,
                .pin_caps = pin.pin_caps,
                .pin_config = pin.pin_config,
                .role = role,
                .sink = sink,
                .pcm_caps = converter_widget.pcm_caps,
                .stream_caps = converter_widget.stream_caps,
                .route = route,
            };
            if (buildOutputPlan(state, candidate) == null) continue;
            if (state.output_count == state.output_catalog.len) {
                ctx.logWarn("HDA.R4D output catalog capacity reached");
                continue;
            }
            state.output_catalog[state.output_count] = candidate;
            state.output_count += 1;
            if (digital and sink.availability != .ready) continue;
            const route_index = outputRouteIndex(role);
            const current = state.output_routes[route_index];
            const current_pin: ?codec_program.PinCandidate = if (current.found)
                .{ .node = current.pin, .config = current.pin_config, .pin_caps = current.pin_caps }
            else
                null;
            const candidate_pin = codec_program.PinCandidate{ .node = pin.node, .config = pin.pin_config, .pin_caps = pin.pin_caps };
            if ((digital and !current.found) or (!digital and codec_program.preferPin(candidate_pin, current_pin))) state.output_routes[route_index] = candidate;
        }
    }

    for (state.output_catalog[0..state.output_count], 0..) |candidate, index| {
        state.control_snapshot.sinks[index] = candidate.sink;
        state.control_has_hdmi = state.control_has_hdmi or candidate.role == .hdmi;
    }
    rejectAmbiguousDisplayPins(state);
    state.output_routes[outputRouteIndex(.hdmi)] = .{};
    for (state.output_catalog[0..state.output_count]) |candidate| if (candidate.role == .hdmi and candidate.sink.availability == .ready) {
        state.output_routes[outputRouteIndex(.hdmi)] = candidate;
        break;
    };
    state.jack_sense = readHeadphoneSense(state, ctx);
    const role = codec_program.chooseActiveRole(
        state.output_routes[outputRouteIndex(.speaker)].found,
        state.output_routes[outputRouteIndex(.headphone)].found,
        state.output_routes[outputRouteIndex(.line_out)].found,
        state.jack_sense,
    );
    if (role) |selected_role| state.output = state.output_routes[outputRouteIndex(selected_role)];
    if (state.output_routes[outputRouteIndex(.hdmi)].found) state.output = state.output_routes[outputRouteIndex(.hdmi)];
    state.jack_next_poll_tick = ctx.tickCount() +| msTicks(ctx, JACK_POLL_MS);
    if (state.output.found) {
        logOutputCandidate(state, ctx);
        logJackPolicy(state, ctx);
    } else {
        ctx.logWarn("HDA.R4D no complete analog output route");
    }
}

fn outputRouteIndex(role: codec_program.PinRole) usize {
    return @intFromEnum(role);
}

fn readHdmiSink(state: *State, ctx: *const r4os.r4dev.DriverContext2, codec: u8, pin: u8) hdmi.Sink {
    const location = (@as(u32, state.info.bus_kind) << 24) | (@as(u32, state.info.bus) << 8) |
        (@as(u32, state.info.device) << 3) | state.info.function;
    const device = @as(u32, state.info.vendor_id) | (@as(u32, state.info.device_id) << 16);
    if (state.display_audio) |outputs| {
        var record: r4os.abi.GfxAudioRoute = .{};
        const rc = outputs.queryAudio(location, device, 0, &record);
        if (rc < 0) return .{ .availability = .waiting_for_eld };
        if (rc == 1) state.display_audio_managed = true;
    }
    const sense = sendVerb(state, makeVerb(codec, pin, VERB_GET_PIN_SENSE, 0)) orelse
        return .{ .availability = .invalid_eld };
    if ((sense & (hdmi.sense_present | hdmi.sense_eld_valid)) != (hdmi.sense_present | hdmi.sense_eld_valid)) return hdmi.inspect(sense, &.{});
    if (state.info.vendor_id == 0x1002 and state.info.device_id == 0x15de) {
        if (!amdDisplayCodec(state, codec)) return .{ .availability = .unsupported };
        return readAmdSink(state, ctx, codec, pin, location, device);
    }
    const size = sendVerb(state, makeVerb(codec, pin, hdmi.get_eld_size, 8)) orelse
        return .{ .availability = .invalid_eld };
    if (size < 20 or size > hdmi.max_eld_bytes)
        return .{ .availability = .invalid_eld };
    var bytes: [hdmi.max_eld_bytes]u8 = undefined;
    const deadline = ctx.tickCount() +| msTicks(ctx, COMMAND_TIMEOUT_MS);
    for (bytes[0..size], 0..) |*byte, index| {
        if (ctx.tickCount() >= deadline)
            return .{ .availability = .invalid_eld };
        const value = sendVerb(state, makeVerb(codec, pin, hdmi.get_eld_byte, @intCast(index))) orelse
            return .{ .availability = .invalid_eld };
        if ((value & hdmi.eld_byte_valid) == 0)
            return .{ .availability = .invalid_eld };
        byte.* = @truncate(value);
    }
    const final_sense = sendVerb(state, makeVerb(codec, pin, VERB_GET_PIN_SENSE, 0)) orelse
        return .{ .availability = .invalid_eld };
    const sink = hdmi.inspect(final_sense, bytes[0..size]);
    if (sink.availability == .invalid_eld)
        return .{ .availability = .invalid_eld };
    return associateHdmiSink(state, sink, bytes[0..size]);
}

fn associateHdmiSink(state: *State, initial: hdmi.Sink, bytes: []const u8) hdmi.Sink {
    var sink = initial;
    if (!state.display_audio_managed or sink.availability != .ready) return sink;
    const location = (@as(u32, state.info.bus_kind) << 24) | (@as(u32, state.info.bus) << 8) |
        (@as(u32, state.info.device) << 3) | state.info.function;
    const device = @as(u32, state.info.vendor_id) | (@as(u32, state.info.device_id) << 16);
    const outputs = state.display_audio orelse return .{ .availability = .waiting_for_eld };
    var index: u32 = 0;
    while (index < r4os.abi.gfx_output_catalog_capacity) : (index += 1) {
        var route: r4os.abi.GfxAudioRoute = .{};
        if (outputs.queryAudio(location, device, index, &route) != 1) break;
        if (!std.mem.eql(u8, &route.port_id, &sink.port_id)) continue;
        sink = hdmi.associate(sink, bytes, route, route.state == r4os.abi.gfx_audio_route_ready);
        var after: r4os.abi.GfxAudioRoute = .{};
        if (outputs.queryAudio(location, device, index, &after) != 1 or !std.meta.eql(route, after)) sink.availability = .waiting_for_eld;
        return sink;
    }
    sink.availability = .waiting_for_eld;
    return sink;
}

fn amdDisplayCodec(state: *const State, codec: u8) bool {
    return state.info.vendor_id == 0x1002 and state.info.device_id == 0x15de and codec < state.codecs.len and
        amd_hdmi.supported(state.codecs[codec].vendor_id, state.codecs[codec].revision_id);
}
const AmdSinkReader = struct {
    state: *State,
    ctx: *const r4os.r4dev.DriverContext2,
    codec: u8,
    pin: u8,
    deadline: u64,
    pub fn verb(self: *const @This(), command: u16, value: u8) ?u32 {
        if (self.ctx.tickCount() >= self.deadline) return null;
        return sendVerb(self.state, makeVerb(self.codec, self.pin, command, value));
    }
};
fn readAmdSink(state: *State, ctx: *const r4os.r4dev.DriverContext2, codec: u8, pin: u8, location: u32, device: u32) hdmi.Sink {
    const outputs = state.display_audio orelse return .{ .availability = .waiting_for_eld };
    // AMD has no standard ELD byte reader. Never trust firmware-only pin
    // presence without this exact driver/source generation and vendor readback.
    state.display_audio_managed = true;
    const reader = AmdSinkReader{ .state = state, .ctx = ctx, .codec = codec, .pin = pin, .deadline = ctx.tickCount() +| msTicks(ctx, COMMAND_TIMEOUT_MS) };
    for (0..r4os.abi.gfx_output_catalog_capacity) |i| {
        var route: r4os.abi.GfxAudioRoute = .{};
        if (outputs.queryAudio(location, device, @intCast(i), &route) != 1) break;
        if (route.state != r4os.abi.gfx_audio_route_ready or route.eld_bytes > route.eld.len) continue;
        if (!amd_hdmi.verify(&reader, route.eld[0..route.eld_bytes])) continue;
        const sense = reader.verb(VERB_GET_PIN_SENSE, 0) orelse return .{ .availability = .invalid_eld };
        var sink = hdmi.inspect(sense, route.eld[0..route.eld_bytes]);
        if (sink.availability != .ready) return sink;
        sink = hdmi.associate(sink, route.eld[0..route.eld_bytes], route, true);
        var after: r4os.abi.GfxAudioRoute = .{};
        if (outputs.queryAudio(location, device, @intCast(i), &after) != 1 or !std.meta.eql(route, after)) sink.availability = .waiting_for_eld;
        return sink;
    }
    return .{ .availability = .waiting_for_eld };
}

fn logHdmiSink(state: *State, ctx: *const r4os.r4dev.DriverContext2, codec: u8, pin: u8, sink: hdmi.Sink) void {
    var line: [192:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.HDMI pci=");
    appendHex(&line, &len, state.info.bus, 2);
    appendText(&line, &len, ":");
    appendHex(&line, &len, state.info.device, 2);
    appendText(&line, &len, ".");
    appendDec(&line, &len, state.info.function);
    appendText(&line, &len, " codec=");
    appendDec(&line, &len, codec);
    appendText(&line, &len, " pin=");
    appendDec(&line, &len, pin);
    appendText(&line, &len, " sink=");
    appendText(&line, &len, @tagName(sink.availability));
    appendText(&line, &len, " name=");
    appendText(&line, &len, sink.name[0..sink.name_len]);
    logLine(ctx, &line, len);
}

fn readHeadphoneSense(state: *State, ctx: *const r4os.r4dev.DriverContext2) codec_program.JackSense {
    const candidate = state.output_routes[outputRouteIndex(.headphone)];
    if (!candidate.found or
        (candidate.pin_caps & PIN_CAP_PRESENCE_DETECT) == 0 or
        (candidate.pin_config & PIN_DEFAULT_NO_PRESENCE) != 0)
    {
        state.jack_poll_supported = false;
        return .unavailable;
    }
    if ((candidate.pin_caps & PIN_CAP_TRIGGER_REQUIRED) != 0) {
        if (sendVerb(state, makeVerb(candidate.codec, candidate.pin, VERB_SET_PIN_SENSE, 0)) == null) {
            state.jack_poll_supported = false;
            return .unavailable;
        }
        ctx.waitTicks(1);
    }
    const response = sendVerb(state, makeVerb(candidate.codec, candidate.pin, VERB_GET_PIN_SENSE, 0)) orelse {
        state.jack_poll_supported = false;
        return .unavailable;
    };
    state.jack_poll_supported = true;
    state.jack_poll_count +%= 1;
    return if ((response & PIN_SENSE_PRESENCE) != 0) .present else .absent;
}

fn clearOutputPath(state: *State) void {
    state.output_path_ok = false;
    state.output_path_fail_count = 0;
    state.output_stream_id = 0;
    state.output_channel_id = 0;
    state.output_pin_control = 0;
    state.output_connection_index = 0xFF;
    state.output_connection_set = false;
    state.output_eapd_set = false;
    state.output_converter_unmuted = false;
    state.output_pin_unmuted = false;
    state.output_program_operations = 0;
}

fn configureOutputPath(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    clearOutputPath(state);
    if (!state.output.found) {
        state.output_path_fail_count += 1;
        noteHdaWarn(state, ctx, "no output candidate");
        return false;
    }

    if (!programOutputCandidate(state, ctx, state.output)) {
        state.output_path_fail_count += 1;
        noteHdaWarn(state, ctx, "codec route verb plan failed");
        return false;
    }
    return true;
}

fn buildOutputPlan(state: *State, candidate: OutputCandidate) ?codec_program.ProgramPlan {
    if (!candidate.found or candidate.codec >= state.codecs.len) return null;
    const info = &state.codecs[candidate.codec];
    const route_count: usize = candidate.route.count;
    if (!info.present or route_count < 2 or route_count > codec_program.max_route_nodes) return null;
    const afg = info.afgs[candidate.afg];
    if (!afg.present) return null;
    var input = codec_program.PlanInput{
        .afg = candidate.afg,
        .afg_power_caps = afg.power_caps,
        .pin_caps = candidate.pin_caps,
        .pin_role = candidate.role,
        .display_port = candidate.sink.display_port,
        .nvidia_dp_layout = info.vendor_id >> 16 == 0x10de,
        .amd_hdmi_rev3 = amdDisplayCodec(state, candidate.codec),
        .pcm_caps = candidate.pcm_caps,
        .stream_caps = candidate.stream_caps,
        .route_count = @intCast(route_count),
    };
    var index: usize = 0;
    while (index < route_count) : (index += 1) {
        const node = candidate.route.nodes[index];
        const widget = info.widgets[node];
        if (!widget.present or widget.afg_node != candidate.afg) return null;
        input.route[index] = .{
            .node = node,
            .kind = widget.kind,
            .widget_caps = widget.caps,
            .input_amp_caps = widget.amp_in_caps,
            .output_amp_caps = widget.amp_out_caps,
            .power_caps = widget.power_caps,
            .connection_index = if (index + 1 < route_count) candidate.route.connection_indices[index] else 0,
            .connection_count = info.topology.edge_count[node],
        };
    }
    return codec_program.buildPlan(&input);
}

fn programOutputCandidate(state: *State, ctx: *const r4os.r4dev.DriverContext2, candidate: OutputCandidate) bool {
    const changed_output = state.output.codec != candidate.codec or state.output.pin != candidate.pin or
        state.output.converter != candidate.converter or !hdmi.sameReceiver(state.output.sink, candidate.sink);
    if (candidate.role == .hdmi) {
        const current = readHdmiSink(state, ctx, candidate.codec, candidate.pin);
        if (current.availability != .ready or !hdmi.sameReceiver(current, candidate.sink)) return false;
        if (!amdDisplayCodec(state, candidate.codec)) {
            const packet_size = sendVerb(state, makeVerb(candidate.codec, candidate.pin, hdmi.get_eld_size, 0)) orelse return false;
            if (packet_size < hdmi.stereoInfoFrame().len) return false;
        }
    }
    state.route_program_plan = buildOutputPlan(state, candidate) orelse return false;
    for (state.route_program_plan.slice()) |operation| {
        if (!executeOutputOperation(state, ctx, candidate.codec, operation)) return false;
    }
    if (candidate.role == .hdmi and !hdmi.sameReceiver(readHdmiSink(state, ctx, candidate.codec, candidate.pin), candidate.sink)) {
        _ = deactivateOutputCandidate(state, candidate);
        return false;
    }
    if (changed_output) state.pcm_cursor.changeOutput();
    state.output = candidate;
    state.output_stream_id = FIRST_STREAM_ID;
    state.output_channel_id = FIRST_CHANNEL_ID;
    state.output_pin_control = PIN_CONTROL_OUT_ENABLE |
        (if (candidate.role == .headphone and (candidate.pin_caps & PIN_CAP_HEADPHONE_DRIVE) != 0) PIN_CONTROL_HEADPHONE_ENABLE else 0);
    state.output_connection_index = candidate.route.connection_indices[0];
    state.output_connection_set = candidate.route.count > 1;
    state.output_eapd_set = (candidate.pin_caps & PIN_CAP_EAPD) != 0;
    state.output_converter_unmuted = (candidate.converter_caps & WIDGET_CAP_OUT_AMP) != 0;
    state.output_pin_unmuted = (candidate.pin_widget_caps & (WIDGET_CAP_IN_AMP | WIDGET_CAP_OUT_AMP)) != 0;
    state.output_program_operations = state.route_program_plan.count;
    state.output_path_ok = true;
    for (state.output_catalog[0..state.output_count], 0..) |item, index| {
        if (item.codec == candidate.codec and item.pin == candidate.pin) {
            @atomicStore(i32, &state.active_output_index, @intCast(index), .release);
            break;
        }
    }
    logOutputPath(state, ctx);
    return true;
}

fn executeOutputOperation(state: *State, ctx: *const r4os.r4dev.DriverContext2, codec: u8, operation: codec_program.Operation) bool {
    return switch (operation.kind) {
        .set_power_d0 => sendVerb(state, makeVerb(codec, operation.node, VERB_SET_POWER_STATE, 0)) != null,
        .verify_power_d0 => waitPowerD0(state, ctx, codec, operation.node),
        .clear_stream, .set_stream => sendVerb(state, makeVerb(codec, operation.node, VERB_SET_STREAM_CHANNEL, @truncate(operation.value))) != null,
        .verify_stream => blk: {
            const response = sendVerb(state, makeVerb(codec, operation.node, 0xF06, 0)) orelse break :blk false;
            break :blk @as(u8, @truncate(response)) == @as(u8, @truncate(operation.value));
        },
        .set_format => blk: {
            ctx.waitTicks(1);
            break :blk sendVerb(state, makeLongVerb(codec, operation.node, VERB_SET_STREAM_FORMAT, operation.value)) != null;
        },
        .verify_format => blk: {
            const response = sendVerb(state, makeVerb(codec, operation.node, VERB_GET_STREAM_FORMAT, 0)) orelse break :blk false;
            break :blk @as(u16, @truncate(response)) == operation.value;
        },
        .set_connection => sendVerb(state, makeVerb(codec, operation.node, VERB_SET_CONNECTION_SELECT, @truncate(operation.value))) != null,
        .set_amp => sendVerb(state, makeLongVerb(codec, operation.node, VERB_SET_AMP_GAIN_MUTE, operation.value)) != null,
        .set_pin_control => sendVerb(state, makeVerb(codec, operation.node, VERB_SET_PIN_CONTROL, @truncate(operation.value))) != null,
        .set_eapd => sendVerb(state, makeVerb(codec, operation.node, VERB_SET_EAPD, @truncate(operation.value))) != null,
        .set_digital => sendVerb(state, makeVerb(codec, operation.node, 0x70d, @truncate(operation.value))) != null,
        .set_channel_count => sendVerb(state, makeVerb(codec, operation.node, 0x72d, @truncate(operation.value))) != null,
        .set_amd_allocation, .set_amd_downmix, .set_amd_remap, .set_amd_ramp, .set_amd_slot, .clear_amd_hbr => blk: {
            const reader = AmdSinkReader{ .state = state, .ctx = ctx, .codec = codec, .pin = operation.node, .deadline = ctx.tickCount() +| msTicks(ctx, COMMAND_TIMEOUT_MS) };
            if (operation.kind == .clear_amd_hbr) break :blk amd_hdmi.pcmMode(&reader);
            const verb: u16 = switch (operation.kind) {
                .set_amd_allocation => amd_hdmi.set_allocation,
                .set_amd_downmix => amd_hdmi.set_downmix,
                .set_amd_remap => amd_hdmi.set_remap,
                .set_amd_ramp => amd_hdmi.set_ramp,
                .set_amd_slot => amd_hdmi.slotVerb(@intCast(operation.value)),
                else => unreachable,
            };
            const value: u8 = if (operation.kind == .set_amd_slot) amd_hdmi.slotValue(@intCast(operation.value), true) else @truncate(operation.value);
            break :blk amd_hdmi.program(&reader, verb, value);
        },
        .set_hdmi_slot => sendVerb(state, makeVerb(codec, operation.node, 0x734, @truncate(operation.value))) != null,
        .set_dip_index => sendVerb(state, makeVerb(codec, operation.node, 0x730, @truncate(operation.value))) != null,
        .set_dip_byte => sendVerb(state, makeVerb(codec, operation.node, 0x731, @truncate(operation.value))) != null,
        .set_dip_xmit => sendVerb(state, makeVerb(codec, operation.node, 0x732, @truncate(operation.value))) != null,
    };
}

fn waitPowerD0(state: *State, ctx: *const r4os.r4dev.DriverContext2, codec: u8, node: u8) bool {
    const deadline = ctx.tickCount() +| msTicks(ctx, COMMAND_TIMEOUT_MS);
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(msTicks(ctx, COMMAND_TIMEOUT_MS) +| 8, .task);
    while (true) {
        if (steps.step(null, false) != .proceed) return false;
        const response = sendVerb(state, makeVerb(codec, node, VERB_GET_POWER_STATE, 0)) orelse return false;
        if ((response & 0x100) != 0) return false;
        if (((response >> 4) & 0x0f) == 0) return true;
        if (ctx.tickCount() >= deadline) return false;
        ctx.waitTicks(1);
    }
}

fn deactivateOutputCandidate(state: *State, candidate: OutputCandidate) bool {
    if (!candidate.found) return true;
    var digital_stopped = true;
    if (candidate.role == .hdmi) {
        if (amdDisplayCodec(state, candidate.codec)) {
            for (0..8) |slot| digital_stopped = (sendVerb(state, makeVerb(candidate.codec, candidate.pin, amd_hdmi.slotVerb(@intCast(slot)), 0)) != null) and digital_stopped;
        } else {
            digital_stopped = sendVerb(state, makeVerb(candidate.codec, candidate.pin, 0x730, 0)) != null;
            digital_stopped = (sendVerb(state, makeVerb(candidate.codec, candidate.pin, 0x732, 0)) != null) and digital_stopped;
        }
        digital_stopped = (sendVerb(state, makeVerb(candidate.codec, candidate.converter, 0x70d, 0)) != null) and digital_stopped;
    }
    const converter_stopped = setConverterStreamChannel(state, candidate.codec, candidate.converter, 0, 0);
    const pin_disabled = setPinControl(state, candidate.codec, candidate.pin, 0);
    return converter_stopped and pin_disabled and digital_stopped;
}

fn switchOutputCandidate(state: *State, ctx: *const r4os.r4dev.DriverContext2, candidate: OutputCandidate) bool {
    if (!candidate.found) return false;
    if (state.output_path_ok and state.output.found and state.output.codec == candidate.codec and state.output.pin == candidate.pin and state.output.converter == candidate.converter) return true;
    const previous = state.output;
    if (!deactivateOutputCandidate(state, previous)) {
        state.jack_switch_fail_count +%= 1;
        return false;
    }
    if (programOutputCandidate(state, ctx, candidate)) {
        state.jack_switch_count +%= 1;
        return true;
    }
    state.jack_switch_fail_count +%= 1;
    _ = deactivateOutputCandidate(state, candidate);
    state.output_path_ok = false;
    @atomicStore(i32, &state.active_output_index, -1, .release);
    if (previous.found) _ = programOutputCandidate(state, ctx, previous);
    return false;
}

fn pollJackAndSwitch(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    if (@atomicLoad(bool, &state.explicit_output, .acquire) or state.output.role == .hdmi) return;
    if (!state.jack_poll_supported) return;
    const now = ctx.tickCount();
    if (now < state.jack_next_poll_tick) return;
    state.jack_next_poll_tick = now +| msTicks(ctx, JACK_POLL_MS);
    const sense = readHeadphoneSense(state, ctx);
    if (sense == state.jack_sense) return;
    const role = codec_program.chooseActiveRole(
        state.output_routes[outputRouteIndex(.speaker)].found,
        state.output_routes[outputRouteIndex(.headphone)].found,
        state.output_routes[outputRouteIndex(.line_out)].found,
        sense,
    ) orelse return;
    if (state.output.role == role) {
        state.jack_sense = sense;
        logJackPolicy(state, ctx);
        return;
    }
    const candidate = state.output_routes[outputRouteIndex(role)];
    if (!acquireStream(state, ctx, 100)) return;
    if (!stopPlayback(state, ctx, true)) {
        releaseStream(state);
        return;
    }
    @atomicStore(bool, &state.route_transition, true, .release);
    releaseStream(state);
    defer @atomicStore(bool, &state.route_transition, false, .release);
    state.catalog_epoch.advance();
    if (switchOutputCandidate(state, ctx, candidate)) {
        state.jack_sense = sense;
        logJackPolicy(state, ctx);
    }
}

fn setupStreamDma(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    state.dma_ready = false;
    if (state.output_count == 0) return false;
    const candidate = if (state.output.found) state.output else state.output_catalog[0];
    const format_ready = codec_program.supportsOutputFormat(candidate.converter_caps, candidate.pcm_caps, candidate.stream_caps, candidate.role == .hdmi);
    const selection = stream_hardware.selectDescriptor(
        state.input_stream_count,
        state.output_stream_count,
        state.bidi_stream_count,
        true,
        format_ready,
    ) orelse {
        state.dma_fail_count += 1;
        noteHdaWarn(state, ctx, "no valid output or bidirectional stream descriptor");
        return false;
    };
    state.stream_desc_index = selection.index;
    state.stream_desc_total = selection.total;
    state.stream_desc_bidirectional = selection.kind == .bidirectional;
    state.stream_desc_offset = REG_STREAM_BASE + (@as(u64, state.stream_desc_index) * STREAM_DESC_SIZE);
    state.stream_desc_base = mmioBase(state) + state.stream_desc_offset;
    state.stream_buffer_count = @intCast(DMA_BUFFER_COUNT);
    state.stream_buffer_bytes = @intCast(DMA_BUFFER_BYTES);
    state.stream_total_bytes = @intCast(DMA_RING_BYTES);
    state.stream_format = HDA_FORMAT_48K_STEREO_S16;

    if (!allocStreamDma(state, ctx)) {
        state.dma_fail_count += 1;
        noteHdaWarn(state, ctx, "stream DMA allocation failed");
        return false;
    }
    _ = setupPositionDma(state, ctx);

    if (!resetStreamDescriptor(state, ctx)) {
        state.dma_fail_count += 1;
        return false;
    }
    clearStreamBuffers(state);
    programBdl(state);
    programStreamDescriptorRegisters(state);
    state.periods = stream_ring.PeriodBook.init(DMA_BUFFER_COUNT);
    state.pcm_queue.clear();
    resetPositionTracking(state);
    updateStreamStatus(state);
    state.dma_ready = true;
    logStreamDma(state, ctx);
    return true;
}

fn setupPositionDma(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    state.position_dma_enabled = false;
    state.position_dma_degraded = false;
    state.position_degradation = .dma_unavailable;
    if (state.stream_desc_total == 0) return false;
    const bytes: u32 = @as(u32, state.stream_desc_total) * 8;
    const max_phys_addr: u64 = if (state.dma_64bit_supported) ~@as(u64, 0) else 0xFFFF_FFFF;
    if (ctx.allocDmaRegionConstrained(bytes, 128, max_phys_addr, &state.position_dma) != 0 or
        state.position_dma.phys_addr == 0 or state.position_dma.virt_addr == 0 or
        state.position_dma.bytes < bytes or (state.position_dma.phys_addr & 0x7f) != 0)
    {
        if (state.position_dma.phys_addr != 0) {
            state.lifecycle.acquireAtomic(.position_dma);
            ctx.freeDmaRegion(&state.position_dma);
        }
        state.position_dma = .{};
        _ = state.lifecycle.releaseAtomic(.position_dma);
        state.position_fallback_count +%= 1;
        noteHdaWarn(state, ctx, "DMA position buffer unavailable; using LPIB");
        return false;
    }
    const layout = stream_hardware.positionLayout(
        state.stream_desc_total,
        state.stream_desc_index,
        state.position_dma.phys_addr,
        state.position_dma.bytes,
        state.dma_64bit_supported,
    ) orelse {
        state.lifecycle.acquireAtomic(.position_dma);
        ctx.freeDmaRegion(&state.position_dma);
        state.position_dma = .{};
        _ = state.lifecycle.releaseAtomic(.position_dma);
        state.position_fallback_count +%= 1;
        noteHdaWarn(state, ctx, "DMA position buffer layout invalid; using LPIB");
        return false;
    };
    state.position_dma_bytes = layout.bytes;
    state.position_dma_entry_offset = layout.entry_offset;
    const memory: [*]u8 = @ptrFromInt(state.position_dma.virt_addr);
    @memset(memory[0..layout.bytes], 0);
    const base = mmioBase(state);
    write32(base + REG_DPLBASE, 0);
    write32(base + REG_DPUBASE, layout.upper_base);
    write32(base + REG_DPLBASE, layout.lower_base | DPLBASE_ENABLE);
    dmaBarrier();
    const expected_low = layout.lower_base | DPLBASE_ENABLE;
    if ((read32(base + REG_DPLBASE) & (DPLBASE_ADDRESS_MASK | DPLBASE_ENABLE)) != expected_low or
        read32(base + REG_DPUBASE) != layout.upper_base)
    {
        shutdownPositionDma(state, ctx);
        state.position_fallback_count +%= 1;
        noteHdaWarn(state, ctx, "DMA position buffer rejected; using LPIB");
        return false;
    }
    state.position_dma_enabled = true;
    state.lifecycle.acquireAtomic(.position_dma);
    state.position_source = .dma;
    state.position_degradation = .none;
    return true;
}

fn shutdownPositionDma(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    if (state.mmio.virt_addr != 0) {
        write32(mmioBase(state) + REG_DPLBASE, 0);
        write32(mmioBase(state) + REG_DPUBASE, 0);
        dmaBarrier();
    }
    if (state.position_dma.phys_addr != 0) ctx.freeDmaRegion(&state.position_dma);
    state.position_dma = .{};
    _ = state.lifecycle.releaseAtomic(.position_dma);
    state.position_dma_bytes = 0;
    state.position_dma_entry_offset = 0;
    state.position_dma_enabled = false;
}

fn allocStreamDma(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    const max_phys_addr: u64 = if (state.dma_64bit_supported) ~@as(u64, 0) else 0xFFFF_FFFF;
    if (state.stream_bdl.phys_addr == 0) {
        if (ctx.allocDmaRegionConstrained(@intCast(@sizeOf(BdlEntry) * DMA_BUFFER_COUNT), 128, max_phys_addr, &state.stream_bdl) != 0) return false;
        if (state.stream_bdl.phys_addr != 0) state.lifecycle.acquireAtomic(.stream_dma);
        if (state.stream_bdl.phys_addr == 0 or state.stream_bdl.virt_addr == 0) return false;
    }

    if (state.stream_dma.phys_addr == 0) {
        if (ctx.allocDmaRegionConstrained(@intCast(DMA_RING_BYTES), 128, max_phys_addr, &state.stream_dma) != 0) return false;
        if (state.stream_dma.phys_addr != 0) state.lifecycle.acquireAtomic(.stream_dma);
        if (state.stream_dma.phys_addr == 0 or state.stream_dma.virt_addr == 0 or state.stream_dma.bytes < DMA_RING_BYTES) return false;
    }
    return true;
}

fn resetStreamDescriptor(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    cancelIdleClose(state);
    state.reset_stream_count += 1;
    const control = read32(state.stream_desc_base + SD_CTL);
    write32(state.stream_desc_base + SD_CTL, control & ~SD_CTL_RUN);
    if (!waitRunClear(state, ctx)) {
        noteHdaWarn(state, ctx, "output stream did not stop");
        return false;
    }
    @atomicStore(bool, &state.silent_carrier, false, .release);
    state.carrier_ready_tick = 0;
    write32(state.stream_desc_base + SD_CTL, read32(state.stream_desc_base + SD_CTL) | SD_CTL_SRST);
    if (!wait32Set(state.stream_desc_base + SD_CTL, SD_CTL_SRST, STREAM_GUARD)) {
        noteHdaWarn(state, ctx, "output stream reset did not assert");
        return false;
    }
    write32(state.stream_desc_base + SD_CTL, read32(state.stream_desc_base + SD_CTL) & ~SD_CTL_SRST);
    if (!wait32Clear(state.stream_desc_base + SD_CTL, SD_CTL_SRST, STREAM_GUARD)) {
        noteHdaWarn(state, ctx, "output stream reset did not clear");
        return false;
    }
    resetPositionTracking(state);
    clearPositionDmaEntry(state);
    state.pcm_cursor.reset();
    write32(state.stream_desc_base + SD_CTL, streamControlBase(state));
    return true;
}

const StoppedStreamControl = struct {
    state: *State,

    pub fn readControl(self: *@This()) u32 {
        return read32(self.state.stream_desc_base + SD_CTL);
    }

    pub fn writeControl(self: *@This(), value: u32) void {
        write32(self.state.stream_desc_base + SD_CTL, value);
    }
};

fn prepareStreamStartControl(state: *State) bool {
    var control = StoppedStreamControl{ .state = state };
    if (stream_hardware.prepareStoppedControl(&control, streamControlBase(state))) return true;
    _ = @atomicRmw(u64, &state.error_count, .Add, 1, .monotonic);
    state.last_error = "stopped stream binding unconfirmed";
    state.output_path_ok = false;
    const ctx = context(state);
    ctx.logError("HDA.R4D stopped stream binding unconfirmed; DMA start refused");
    return false;
}
fn streamControlBase(state: *State) u32 {
    const stream_bits: u32 = @as(u32, state.output_stream_id & 0x0F) << SD_CTL_STREAM_SHIFT;
    return stream_bits | (if (state.stream_desc_bidirectional) SD_CTL_DIRECTION_OUTPUT else 0);
}

fn clearPositionDmaEntry(state: *State) void {
    if (!state.position_dma_enabled or state.position_dma.virt_addr == 0) return;
    const offset: usize = state.position_dma_entry_offset;
    if (offset + 8 > state.position_dma_bytes) return;
    const bytes: [*]u8 = @ptrFromInt(state.position_dma.virt_addr);
    @memset(bytes[offset .. offset + 8], 0);
    dmaBarrier();
}

fn resetPositionTracking(state: *State) void {
    state.idle_postroll.reset();
    state.position_progress.reset();
    state.position_tick_valid = false;
    state.position_observed_tick = 0;
    state.position_failure_streak = 0;
}

fn clearStreamBuffers(state: *State) void {
    state.pcm_cursor.clearIdle();
    if (state.stream_dma.virt_addr == 0) return;
    const ptr: [*]u8 = @ptrFromInt(state.stream_dma.virt_addr);
    @memset(ptr[0..DMA_RING_BYTES], 0);
}

fn programBdl(state: *State) void {
    if (state.stream_bdl.virt_addr == 0) return;
    const bdl: [*]volatile BdlEntry = @ptrFromInt(state.stream_bdl.virt_addr);
    var i: usize = 0;
    while (i < DMA_BUFFER_COUNT) : (i += 1) {
        bdl[i] = .{
            .addr = state.stream_dma.phys_addr + i * DMA_BUFFER_BYTES,
            .length = @intCast(DMA_BUFFER_BYTES),
            .flags = HDA_BDL_IOC,
        };
    }
}

fn programStreamDescriptorRegisters(state: *State) void {
    write32(state.stream_desc_base + SD_BDPL, @truncate(state.stream_bdl.phys_addr));
    write32(state.stream_desc_base + SD_BDPU, @truncate(state.stream_bdl.phys_addr >> 32));
    write32(state.stream_desc_base + SD_CBL, state.stream_total_bytes);
    write16(state.stream_desc_base + SD_LVI, @intCast(DMA_BUFFER_COUNT - 1));
    write16(state.stream_desc_base + SD_FORMAT, state.stream_format);
    write8(state.stream_desc_base + SD_STS, SD_STS_CLEAR);
}

fn setupInterrupts(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    state.irq_registered = false;
    state.irq_mode = 0;
    state.irq_route_count = 0;
    state.irq_active_route = 0xFF;
    state.irq_routes = .{0xFF} ** IRQ_ROUTE_CAPACITY;
    state.intx_route_exact = false;
    disableInterrupts(state);
    if (optionDisabled(ctx, "irq")) return false;

    if (!optionDisabled(ctx, "msi")) {
        const msi_irq = ctx.pciEnableMsi(state.info);
        if (msi_irq >= 0) {
            state.irq_mode = 2;
            if (msi_irq < 32) {
                const route: u8 = @intCast(msi_irq);
                if (ctx.irqRegister(route, irqHandler, @intFromPtr(state), r4os.abi.irq_flag_msi) == 0) {
                    state.irq_routes[0] = route;
                    state.irq_route_count = 1;
                    state.irq_registered = true;
                }
            }
            if (!state.irq_registered) {
                if (ctx.pciDisableMsi(state.info) != 0) return false;
                state.irq_mode = 0;
            }
        }
    }

    if (!state.irq_registered) {
        const route = irq_recovery.exactIntxRoute(state.info.interrupt_line, state.info.interrupt_pin) orelse {
            noteHdaWarn(state, ctx, "no exact PCI INTx route and MSI unavailable");
            return false;
        };
        if (!registerIrqRoute(state, ctx, route)) {
            noteHdaWarn(state, ctx, "exact PCI INTx route registration failed");
            return false;
        }
        state.irq_registered = true;
        state.irq_mode = 1;
        state.intx_route_exact = true;
    }
    if (!state.irq_registered) return false;

    write8(state.stream_desc_base + SD_STS, SD_STS_CLEAR);
    const stream_mask = @as(u32, 1) << @intCast(state.stream_desc_index);
    write32(mmioBase(state) + REG_INTCTL, INTCTL_GIE | stream_mask);
    state.lifecycle.acquireAtomic(.irq);
    logInterruptSetup(state, ctx);
    return true;
}

fn registerIrqRoute(state: *State, ctx: *const r4os.r4dev.DriverContext2, route: u8) bool {
    if (route >= 32 or state.irq_route_count >= state.irq_routes.len) return false;
    var index: usize = 0;
    while (index < state.irq_route_count) : (index += 1) {
        if (state.irq_routes[index] == route) return true;
    }
    if (ctx.irqRegister(route, irqHandler, @intFromPtr(state), r4os.abi.irq_flag_shared | r4os.abi.irq_flag_level_low) != 0) return false;
    state.irq_routes[state.irq_route_count] = route;
    state.irq_route_count += 1;
    return true;
}

fn disableInterrupts(state: *State) void {
    if (state.mmio.virt_addr == 0) return;
    write32(mmioBase(state) + REG_INTCTL, 0);
    if (state.stream_desc_base != 0) {
        write32(state.stream_desc_base + SD_CTL, read32(state.stream_desc_base + SD_CTL) & ~SD_CTL_IRQ_ENABLE);
        write8(state.stream_desc_base + SD_STS, SD_STS_CLEAR);
    }
}

fn unregisterInterrupts(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    const used_msi = state.irq_mode == 2;
    var remaining: usize = 0;
    var index: usize = 0;
    while (index < state.irq_route_count) : (index += 1) {
        const route = state.irq_routes[index];
        if (route >= 32 or ctx.irqUnregister(route, irqHandler, @intFromPtr(state)) != 0) {
            state.irq_routes[remaining] = route;
            remaining += 1;
        }
    }
    var clear_index = remaining;
    while (clear_index < state.irq_routes.len) : (clear_index += 1) state.irq_routes[clear_index] = 0xFF;
    state.irq_route_count = remaining;
    state.irq_registered = remaining != 0;
    if (remaining != 0) return false;
    if (used_msi and ctx.pciDisableMsi(state.info) != 0) return false;
    state.irq_mode = 0;
    state.irq_active_route = 0xFF;
    state.irq_routes = .{0xFF} ** IRQ_ROUTE_CAPACITY;
    state.intx_route_exact = false;
    _ = state.lifecycle.releaseAtomic(.irq);
    return true;
}

fn irqHandler(irq: u8, raw_context: usize) callconv(.c) u32 {
    const s: *State = @ptrFromInt(raw_context);
    if (!@atomicLoad(bool, &s.present, .acquire) or s.stream_desc_base == 0) return 0;
    const stream_mask = @as(u32, 1) << @intCast(s.stream_desc_index);
    const int_status = read32(s.mmio.virt_addr + REG_INTSTS);
    const stream_status = read8(s.stream_desc_base + SD_STS);
    if (@atomicLoad(bool, &s.silent_carrier, .acquire) and (stream_status & (SD_STS_FIFOE | SD_STS_DESE)) == 0) {
        // A final in-flight MSI or an unrelated shared IRQ can observe BCIS
        // even with IOCE clear. Silent ring laps are not refill work.
        if ((stream_status & SD_STS_BCIS) != 0) write8(s.stream_desc_base + SD_STS, SD_STS_BCIS);
        return if ((int_status & stream_mask) != 0) r4os.abi.irq_result_handled else 0;
    }
    const event = irq_recovery.decodeStatus(stream_status);
    if ((int_status & stream_mask) == 0 and event.acknowledge == 0) {
        _ = @atomicRmw(u64, &s.irq_unhandled, .Add, 1, .acq_rel);
        return 0;
    }

    _ = @atomicRmw(u64, &s.irq_count, .Add, 1, .acq_rel);
    @atomicStore(u8, &s.irq_active_route, irq, .release);
    if (event.completion) _ = @atomicRmw(u64, &s.bcis_count, .Add, 1, .acq_rel);
    if (event.fifo_error) _ = @atomicRmw(u64, &s.fifo_error_count, .Add, 1, .acq_rel);
    if (event.descriptor_error) _ = @atomicRmw(u64, &s.descriptor_error_count, .Add, 1, .acq_rel);
    s.recovery_latch.note(event);
    if (event.acknowledge != 0) write8(s.stream_desc_base + SD_STS, event.acknowledge);
    _ = @atomicRmw(u64, &s.irq_generation, .Add, 1, .acq_rel);
    if (!@atomicLoad(bool, &s.shutting_down, .acquire)) scheduleRefillWork(s);
    _ = @atomicRmw(u64, &s.irq_handled, .Add, 1, .acq_rel);
    return r4os.abi.irq_result_handled;
}

fn scheduleRefillWork(s: *State) void {
    if (@atomicLoad(bool, &s.control_quiescing, .acquire)) return;
    if (!work_gate.maySchedule(&s.shutting_down, &s.synchronous_stop)) return;
    if (@atomicRmw(bool, &s.work_pending, .Xchg, true, .acq_rel)) return;
    @atomicStore(bool, &s.refill_waiting, false, .release);
    const ctx = r4os.r4dev.DriverContext2.init(s.api);
    var free_index: ?usize = null;
    for (s.work_handles[0..WORK_HANDLE_CAPACITY], 0..) |*handle, index| {
        if (@atomicLoad(u32, handle, .acquire) == 0) {
            free_index = index;
            break;
        }
    }
    const index = free_index orelse {
        _ = @atomicRmw(u64, &s.irq_work_dropped, .Add, 1, .acq_rel);
        @atomicStore(bool, &s.work_pending, false, .release);
        return;
    };

    const budget_ticks = @min(r4os.abi.driver_work_deadline_max_budget_ticks, msTicks(&ctx, REFILL_BUDGET_MS));
    const request = r4os.abi.DriverWorkRequest{
        .handler = refillWork,
        .context = @intFromPtr(s),
        .flags = r4os.abi.driver_work_flag_from_irq,
        .serial_key = @intFromPtr(s),
        .deadline_tick = ctx.tickCount() +| msTicks(&ctx, REFILL_DEADLINE_MS),
        .budget_ticks = @max(@as(u64, 1), budget_ticks),
    };
    var handle: u32 = 0;
    if (ctx.workSubmitRequest(&request, &handle) != 0 or handle == 0) {
        _ = @atomicRmw(u64, &s.irq_work_dropped, .Add, 1, .acq_rel);
        @atomicStore(bool, &s.work_pending, false, .release);
        return;
    }
    @atomicStore(u32, &s.work_handles[index], handle, .release);
    s.lifecycle.acquireAtomic(.work);
    _ = @atomicRmw(u64, &s.irq_work_submitted, .Add, 1, .acq_rel);
}

fn refillWork(raw_context: usize) callconv(.c) i32 {
    const s: *State = @ptrFromInt(raw_context);
    const state = s;
    const ctx = r4os.r4dev.DriverContext2.init(s.api);
    releaseCompletedWork(state, &ctx, .worker);
    const observed_generation = @atomicLoad(u64, &s.irq_generation, .acquire);
    var completed = false;
    if (!@atomicLoad(bool, &s.shutting_down, .acquire)) {
        if (tryAcquireStream(state)) {
            defer releaseStream(state);
            completed = true;
            if (@atomicLoad(bool, &s.route_transition, .acquire)) return finishRefillTransition(s);
            const overlapping_control = @atomicLoad(bool, &s.control_io_active, .acquire);
            const refills_before = s.refill_count;
            const status_bits = s.recovery_latch.take();
            if (status_bits != 0) {
                const reason: [*:0]const u8 = if ((status_bits & SD_STS_DESE) != 0 and (status_bits & SD_STS_FIFOE) != 0)
                    "descriptor and fifo error"
                else if ((status_bits & SD_STS_DESE) != 0)
                    "descriptor error"
                else if ((status_bits & SD_STS_FIFOE) != 0)
                    "fifo error"
                else
                    "stream error";
                _ = recoverStream(state, &ctx, reason);
            } else {
                refreshPlaybackPosition(state, &ctx);
                fillDmaPeriods(state, &ctx);
                startPlaybackIfNeeded(state);
            }
            if (overlapping_control and s.refill_count != refills_before)
                _ = @atomicRmw(u64, &s.refill_during_control, .Add, 1, .monotonic);
        }
    }
    const finish = if (completed)
        work_gate.finishPass(&s.work_pending, &s.irq_generation, observed_generation, &s.shutting_down, &s.synchronous_stop, true)
    else blk: {
        _ = @atomicRmw(u64, &s.refill_contended, .Add, 1, .monotonic);
        break :blk work_gate.parkContended(&s.work_pending, &s.refill_waiting, &s.stream_lock, &s.irq_generation, observed_generation, &s.shutting_down, &s.synchronous_stop);
    };
    if (finish == .resubmit) scheduleRefillWork(s);
    if (completed) ctx.notifyAudioOutputProgress();
    return 0;
}

fn finishRefillTransition(state: *State) i32 {
    @atomicStore(bool, &state.work_pending, false, .release);
    return 0;
}

test "period work notifies only after releasing the stream and supports old tables" {
    const Probe = struct {
        var owner: ?*State = null;
        var calls: usize = 0;
        fn notify() callconv(.c) void {
            const current = owner.?;
            std.debug.assert(!current.stream_lock and !current.work_pending);
            calls += 1;
        }
    };
    var api: r4os.abi.DriverApi2 = undefined;
    @memset(std.mem.asBytes(&api), 0);
    api.magic = r4os.technical2.abi.driver_magic;
    api.version = r4os.technical2.abi.driver_version;
    api.size = @sizeOf(r4os.abi.DriverApi2);
    api.audio_output_progress = Probe.notify;
    var local: State = .{ .api = &api, .work_pending = true };
    Probe.owner = &local;
    Probe.calls = 0;
    defer Probe.owner = null;
    try std.testing.expectEqual(@as(i32, 0), refillWork(@intFromPtr(&local)));
    try std.testing.expectEqual(@as(usize, 1), Probe.calls);
    api.size = @offsetOf(r4os.abi.DriverApi2, "audio_output_progress");
    try std.testing.expectEqual(@as(i32, 0), refillWork(@intFromPtr(&local)));
    try std.testing.expectEqual(@as(usize, 1), Probe.calls);
    api.size = @sizeOf(r4os.abi.DriverApi2);
    local.shutting_down = true;
    try std.testing.expectEqual(@as(i32, 0), refillWork(@intFromPtr(&local)));
    try std.testing.expectEqual(@as(usize, 1), Probe.calls);
}

fn releaseCompletedWork(state: *State, ctx: *const r4os.r4dev.DriverContext2, reap_context: irq_recovery.ReapContext) void {
    if (!state.completion_reap_gate.tryClaim(reap_context)) return;
    defer state.completion_reap_gate.release();
    for (&state.work_handles, 0..) |*stored, index| {
        if (index == WORK_HANDLE_CAPACITY + 4 and @atomicLoad(bool, &state.idle_close_receipt, .acquire)) continue;
        const handle = @atomicLoad(u32, stored, .acquire);
        if (handle == 0) continue;
        var status: r4os.abi.DriverCompletionStatus = .{};
        if (ctx.completionStatus(handle, &status) != 0) continue;
        if (status.state != r4os.abi.driver_work_state_completed and status.state != r4os.abi.driver_work_state_cancelled) continue;
        if (ctx.completionRelease(handle) == 0) {
            _ = @cmpxchgStrong(u32, stored, handle, 0, .acq_rel, .acquire);
        }
    }
    syncWorkOwnership(state);
}

fn releaseDriverWork(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    @atomicStore(bool, &state.control_quiescing, true, .release);
    defer @atomicStore(bool, &state.control_quiescing, false, .release);
    @atomicStore(bool, &state.work_pending, false, .release);
    const gate_deadline = ctx.tickCount() +| msTicks(ctx, 100);
    while (!state.completion_reap_gate.tryClaim(.task)) {
        if (ctx.tickCount() >= gate_deadline) return false;
        ctx.waitTicks(1);
    }
    defer state.completion_reap_gate.release();
    var quiesced = true;
    for (&state.work_handles) |*stored| {
        const handle = @atomicLoad(u32, stored, .acquire);
        if (handle == 0) continue;
        var status: r4os.abi.DriverCompletionStatus = .{};
        if (ctx.completionStatus(handle, &status) == 0 and status.state == r4os.abi.driver_work_state_queued) _ = ctx.workCancel(handle);
        var result: i32 = 0;
        const wait_result = ctx.completionWait(handle, msTicks(ctx, 100), &result);
        if (wait_result != 0 and wait_result != r4os.abi.driver_work_result_cancelled) {
            quiesced = false;
            continue;
        }
        if (ctx.completionRelease(handle) == 0) {
            @atomicStore(u32, stored, 0, .release);
        } else {
            quiesced = false;
        }
    }
    syncWorkOwnership(state);
    if (quiesced) {
        // Cancelled queued callbacks never run their pending epilogue. Clear
        // claims only after the actual handles have joined and been released.
        @atomicStore(bool, &state.control_pending, false, .release);
        @atomicStore(bool, &state.control_wait_owner, false, .release);
        @atomicStore(bool, &state.control_wait_stream, false, .release);
        @atomicStore(bool, &state.refill_waiting, false, .release);
        state.control_probe.reset();
    }
    return quiesced;
}

fn releaseIdleRefillWork(state: *State, ctx: *const r4os.r4dev.DriverContext2) idle_drain.Retirement {
    if (!state.completion_reap_gate.tryClaim(.task)) return .pending;
    defer state.completion_reap_gate.release();
    defer syncWorkOwnership(state);
    var pending = false;
    for (state.work_handles[0..WORK_HANDLE_CAPACITY]) |*stored| {
        const handle = @atomicLoad(u32, stored, .acquire);
        if (handle == 0) continue;
        var status: r4os.abi.DriverCompletionStatus = .{};
        if (ctx.completionStatus(handle, &status) != 0) return .failed;
        if (status.state == r4os.abi.driver_work_state_queued) _ = ctx.workCancel(handle);
        if (status.state != r4os.abi.driver_work_state_completed and status.state != r4os.abi.driver_work_state_cancelled) {
            pending = true;
            continue;
        }
        if (ctx.completionRelease(handle) != 0) {
            pending = true;
            continue;
        }
        @atomicStore(u32, stored, 0, .release);
    }
    if (pending) return .pending;
    @atomicStore(bool, &state.work_pending, false, .release);
    @atomicStore(bool, &state.refill_waiting, false, .release);
    return .complete;
}

fn syncWorkOwnership(state: *State) void {
    for (&state.work_handles) |*stored| {
        if (@atomicLoad(u32, stored, .acquire) != 0) {
            state.lifecycle.acquireAtomic(.work);
            return;
        }
    }
    _ = state.lifecycle.releaseAtomic(.work);
}

fn waitRunClear(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    if ((read32(state.stream_desc_base + SD_CTL) & SD_CTL_RUN) == 0) return true;
    const deadline = ctx.tickCount() + msTicks(ctx, RUN_CLEAR_TIMEOUT_MS);
    while ((read32(state.stream_desc_base + SD_CTL) & SD_CTL_RUN) != 0) {
        if (ctx.tickCount() >= deadline) return false;
        ctx.waitTicks(1);
    }
    return true;
}

fn registerPlaybackBackend(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    state.backend = .{
        .output_query = queryOutput,
        .output_select = selectOutput,
        .output_active = activeOutput,
        .idle = idlePlaybackBackend,
        .write_tracked = writePcmTracked,
        .playback = backendPlayback,
        .flow = backendFlow,
        .formats = r4os.abi.audio_backend_format_s16le | r4os.abi.audio_backend_format_u8,
        .min_rate = MIN_RATE,
        .max_rate = MAX_RATE,
        .preferred_rate = pcm.TARGET_RATE,
        .max_channels = pcm.TARGET_CHANNELS,
        .context = state,
        .write_pcm = writePcm,
        .stop = stopPlaybackBackend,
        .shutdown = shutdownBackend,
        .status = backendStatus,
    };
    const rc = ctx.registerAudioOutputBackend(&state.backend_name, &state.backend);
    state.last_result = rc;
    if (rc != 0) {
        _ = @atomicRmw(u64, &state.error_count, .Add, 1, .monotonic);
        return false;
    }
    state.backend_registered = true;
    state.lifecycle.acquireAtomic(.backend);
    state.last_result = ctx.registerAudioOutputEpoch(&state.backend_name, outputEpoch);
    if (state.last_result != 0) {
        _ = unregisterPlaybackBackend(state, ctx);
        return false;
    }
    return true;
}

fn unregisterPlaybackBackend(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    if (!state.backend_registered) return true;
    if (ctx.unregisterAudioBackend(&state.backend_name) != 0) return false;
    state.backend_registered = false;
    _ = state.lifecycle.releaseAtomic(.backend);
    return true;
}

fn acceptsPcmInput(rate: u32, channels: u16, format: u16) bool {
    if (rate < MIN_RATE or rate > MAX_RATE) return false;
    if (channels == 0 or channels > pcm.TARGET_CHANNELS) return false;
    return format == pcm.FORMAT_S16LE or format == pcm.FORMAT_U8;
}

fn refreshOutputs(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    if (!state.control_has_hdmi and (!state.jack_poll_supported or @atomicLoad(bool, &state.explicit_output, .acquire))) return;
    if (ctx.tickCount() < @atomicLoad(u64, &state.output_poll_tick, .acquire)) return;
    scheduleControlWork(state);
}

fn scheduleControlWork(state: *State) void {
    if (!@atomicLoad(bool, &state.present, .acquire) or
        @atomicLoad(bool, &state.shutting_down, .acquire) or
        @atomicLoad(bool, &state.control_quiescing, .acquire)) return;
    if (@atomicRmw(bool, &state.control_pending, .Xchg, true, .acq_rel)) return;
    @atomicStore(bool, &state.control_wait_owner, false, .release);
    @atomicStore(bool, &state.control_wait_stream, false, .release);
    const ctx = context(state);
    for (state.work_handles[WORK_HANDLE_CAPACITY .. WORK_HANDLE_CAPACITY + 4]) |*stored| {
        if (@atomicLoad(u32, stored, .acquire) != 0) continue;
        var handle: u32 = 0;
        // Standard ELD probes retain one normal Work completion across bounded
        // turns. The audio-deadline lane and its original budget are untouched.
        const flags: u32 = if (continuingControl(state)) r4os.abi.driver_work_flag_continuation else 0;
        if (ctx.workSubmit(controlWork, @intFromPtr(state), flags, &handle) != 0 or handle == 0) break;
        @atomicStore(u32, stored, handle, .release);
        state.lifecycle.acquireAtomic(.work);
        return;
    }
    @atomicStore(bool, &state.control_pending, false, .release);
}

fn acquireControl(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    const deadline = ctx.tickCount() +| msTicks(ctx, 100);
    while (@atomicRmw(bool, &state.control_lock, .Xchg, true, .acq_rel)) {
        if (ctx.tickCount() >= deadline) return false;
        ctx.waitTicks(1);
    }
    return true;
}

fn releaseControl(state: *State) void {
    @atomicStore(bool, &state.control_lock, false, .release);
    if (@atomicLoad(bool, &state.control_wait_owner, .acquire)) scheduleControlWork(state);
}

fn finishControlWork(state: *State) void {
    // Wait flags remain set if an unlock encounters pending still claimed.
    // Recheck both owners after dropping pending to close that lost-wake race.
    @atomicStore(bool, &state.control_pending, false, .release);
    if ((@atomicLoad(bool, &state.control_wait_owner, .acquire) and !@atomicLoad(bool, &state.control_lock, .acquire)) or
        (@atomicLoad(bool, &state.control_wait_stream, .acquire) and !@atomicLoad(bool, &state.stream_lock, .acquire)))
        scheduleControlWork(state);
}

fn continuingControl(state: *const State) bool {
    // The AMD vendor-specific receiver protocol is a distinct, unchanged
    // operation; it is not silently admitted as a standard ELD continuation.
    return state.control_has_hdmi and !(state.info.vendor_id == 0x1002 and state.info.device_id == 0x15de);
}

const EldReader = struct {
    state: *State,
    ctx: *const r4os.r4dev.DriverContext2,
    codec: u8,
    pin: u8,
    verbs: *u64,
    pub fn tick(self: *const @This()) u64 {
        return self.ctx.tickCount();
    }
    pub fn timeoutTicks(self: *const @This()) u64 {
        return msTicks(self.ctx, COMMAND_TIMEOUT_MS);
    }
    pub fn verb(self: *const @This(), command: u16, payload: u8) ?u32 {
        self.verbs.* += 1;
        return sendVerb(self.state, makeVerb(self.codec, self.pin, command, payload));
    }
};

fn controlWork(raw: usize) callconv(.c) i32 {
    const state: *State = @ptrFromInt(raw);
    const ctx = context(state);
    releaseCompletedWork(state, &ctx, .worker);
    var resumed = false;
    defer if (!resumed) finishControlWork(state);
    if (@atomicLoad(bool, &state.shutting_down, .acquire) or @atomicLoad(bool, &state.control_quiescing, .acquire)) return 0;
    if (@atomicRmw(bool, &state.control_lock, .Xchg, true, .acq_rel)) {
        if (continuingControl(state)) {
            resumed = true;
            return r4os.abi.driver_work_result_wait;
        }
        @atomicStore(bool, &state.control_wait_owner, true, .release);
        return 0;
    }
    defer releaseControl(state);
    if (!state.control_result_ready) {
        // One physical pin (one existing bounded ELD read) per callback.
        // The next producer/query advances the remaining finite sweep; there
        // is no timer thread, periodic scan or immediate control retry loop.
        @atomicStore(bool, &state.control_io_active, true, .release);
        defer @atomicStore(bool, &state.control_io_active, false, .release);
        var index = state.control_cursor;
        while (index < state.output_count and state.output_catalog[index].role != .hdmi) : (index += 1) {}
        if (index < state.output_count) {
            const candidate = state.output_catalog[index];
            var sink: hdmi.Sink = undefined;
            if (continuingControl(state)) {
                if (state.control_probe.phase != .idle and state.control_probe_generation != state.control_snapshot.generation) {
                    // Explicit route selection published newer observations
                    // between turns. Discard this old scratch without ever
                    // publishing its partial bytes over the newer generation.
                    state.control_probe.reset();
                    return 0;
                }
                if (state.control_probe.phase == .idle) {
                    const location = (@as(u32, state.info.bus_kind) << 24) | (@as(u32, state.info.bus) << 8) |
                        (@as(u32, state.info.device) << 3) | state.info.function;
                    const device = @as(u32, state.info.vendor_id) | (@as(u32, state.info.device_id) << 16);
                    var available = true;
                    if (state.display_audio) |outputs| {
                        var record: r4os.abi.GfxAudioRoute = .{};
                        const rc = outputs.queryAudio(location, device, 0, &record);
                        if (rc < 0) available = false;
                        if (rc == 1) state.display_audio_managed = true;
                    }
                    state.control_probe.begin();
                    state.control_probe_generation = state.control_snapshot.generation;
                    if (!available) {
                        state.control_probe.sink = .{ .availability = .waiting_for_eld };
                        state.control_probe.phase = .done;
                    }
                }
                var verbs: u64 = 0;
                const reader = EldReader{ .state = state, .ctx = &ctx, .codec = candidate.codec, .pin = candidate.pin, .verbs = &verbs };
                var steps: usize = 0;
                while (steps < eld_probe.verbs_per_turn and state.control_probe.phase != .done) : (steps += 1)
                    state.control_probe.step(&reader);
                _ = @atomicRmw(u64, &state.control_steps, .Add, 1, .monotonic);
                _ = @atomicRmw(u64, &state.control_max_verbs, .Max, verbs, .monotonic);
                if (state.control_probe.phase != .done) {
                    _ = @atomicRmw(u64, &state.control_continuations, .Add, 1, .monotonic);
                    // Both deferred control/IO flags and the physical control
                    // lock are released before the kernel sees this result.
                    resumed = true;
                    return r4os.abi.driver_work_result_continue;
                }
                sink = associateHdmiSink(state, state.control_probe.sink, state.control_probe.bytes[0..state.control_probe.size]);
                state.control_probe.reset();
            } else sink = readHdmiSink(state, &ctx, candidate.codec, candidate.pin);
            if (sink.availability != state.control_snapshot.sinks[index].availability)
                logHdmiSink(state, &ctx, candidate.codec, candidate.pin, sink);
            state.control_snapshot.observe(index, sink);
            state.control_cursor = index + 1;
            _ = @atomicRmw(u64, &state.control_polls, .Add, 1, .monotonic);
        } else state.control_cursor = state.output_count;
        @atomicStore(bool, &state.control_io_active, false, .release);
        state.control_result_ready = true;
    }
    if (!publishControlSnapshot(state, &ctx)) {
        if (continuingControl(state)) {
            resumed = true;
            return r4os.abi.driver_work_result_wait;
        }
        @atomicStore(bool, &state.control_wait_stream, true, .release);
        return 0;
    }
    state.control_result_ready = false;
    var next = state.control_cursor;
    while (next < state.output_count and state.output_catalog[next].role != .hdmi) : (next += 1) {}
    if (next >= state.output_count) {
        // Analog jack sensing also belongs to the codec control owner. A
        // real route change first stops DMA, then drops the stream lock.
        pollJackAndSwitch(state, &ctx);
        state.control_cursor = 0;
        @atomicStore(u64, &state.output_poll_tick, ctx.tickCount() +| msTicks(&ctx, JACK_POLL_MS), .release);
    }
    return 0;
}

fn publishControlSnapshot(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    if (!tryAcquireStream(state)) return false;
    if (state.published_snapshot_generation != state.control_snapshot.generation) state.catalog_epoch.advance();
    for (state.output_catalog[0..state.output_count], 0..) |*candidate, index| {
        if (candidate.role == .hdmi) candidate.sink = state.control_snapshot.checked(index, state.output_count);
    }
    state.published_snapshot_generation = state.control_snapshot.generation;
    _ = @atomicRmw(u64, &state.control_publications, .Add, 1, .monotonic);
    const active = @atomicLoad(i32, &state.active_output_index, .acquire);
    var revoke: ?OutputCandidate = null;
    if (active >= 0 and active < state.output_count) {
        const candidate = state.output_catalog[@intCast(active)];
        if (candidate.role == .hdmi and output_snapshot.invalidates(state.output.sink, candidate.sink)) {
            // Actual hotplug invalidates the complete published route before
            // any caller can accept PCM against its old receiver generation.
            _ = stopPlayback(state, ctx, false);
            state.pcm_cursor.changeOutput();
            @atomicStore(bool, &state.route_transition, true, .release);
            state.catalog_epoch.advance();
            state.output_path_ok = false;
            @atomicStore(i32, &state.active_output_index, -1, .release);
            revoke = state.output;
            _ = @atomicRmw(u64, &state.control_invalidations, .Add, 1, .monotonic);
        }
    }
    releaseStream(state);
    if (revoke) |candidate| {
        _ = deactivateOutputCandidate(state, candidate);
        @atomicStore(bool, &state.route_transition, false, .release);
    }
    return true;
}
fn rejectAmbiguousDisplayPins(state: *State) void {
    var ambiguous: [32]bool = @splat(false);
    for (state.output_catalog[0..state.output_count], 0..) |candidate, index| {
        if (candidate.role != .hdmi or candidate.sink.availability != .ready) continue;
        for (state.output_catalog[0..index], 0..) |previous, prior| {
            if (previous.role == .hdmi and previous.sink.availability == .ready and hdmi.sameDisplayPort(previous.sink, candidate.sink)) {
                ambiguous[prior] = true;
                ambiguous[index] = true;
            }
        }
    }
    for (state.output_catalog[0..state.output_count], 0..) |*candidate, index| if (ambiguous[index]) {
        candidate.sink.availability = .invalid_eld;
    };
}

fn outputAvailability(candidate: OutputCandidate) u32 {
    if (candidate.role != .hdmi) return r4os.abi.audio_output_available;
    return switch (candidate.sink.availability) {
        .ready => r4os.abi.audio_output_available,
        .absent => r4os.abi.audio_output_unavailable,
        .waiting_for_eld => r4os.abi.audio_output_waiting_for_eld,
        .invalid_eld => r4os.abi.audio_output_invalid_eld,
        .unsupported => r4os.abi.audio_output_unsupported,
    };
}

fn queryOutput(raw: u64, index: u32, out: *r4os.abi.AudioOutputInfo) callconv(.c) i32 {
    const state: *State = @ptrFromInt(raw);
    out.* = .{};
    if (index >= state.output_count) return 0;
    const ctx = context(state);
    releaseCompletedWork(state, &ctx, .task);
    refreshOutputs(state, &ctx);
    if (!tryAcquireStream(state)) return r4os.abi.service_api_result_busy;
    defer releaseStream(state);
    const candidate = state.output_catalog[index];
    var len: usize = 0;
    appendText(&out.id, &len, "HDA-");
    appendHex(&out.id, &len, state.info.bus_kind, 1);
    appendHex(&out.id, &len, state.info.bus, 2);
    appendHex(&out.id, &len, state.info.device, 2);
    appendHex(&out.id, &len, state.info.function, 1);
    appendText(&out.id, &len, "-");
    appendHex(&out.id, &len, state.info.vendor_id, 4);
    appendHex(&out.id, &len, state.info.device_id, 4);
    appendText(&out.id, &len, "-");
    appendHex(&out.id, &len, state.codecs[candidate.codec].vendor_id, 8);
    appendHex(&out.id, &len, candidate.codec, 1);
    appendHex(&out.id, &len, candidate.pin, 2);
    len = 0;
    appendText(&out.name, &len, outputRoleName(candidate.role));
    appendText(&out.name, &len, " ");
    if (candidate.role == .hdmi and candidate.sink.name_len != 0) {
        appendText(&out.name, &len, candidate.sink.name[0..candidate.sink.name_len]);
        appendText(&out.name, &len, " ");
    }
    appendHex(&out.name, &len, state.info.bus, 2);
    appendText(&out.name, &len, ":");
    appendHex(&out.name, &len, state.info.device, 2);
    appendText(&out.name, &len, ".");
    appendDec(&out.name, &len, state.info.function);
    appendText(&out.name, &len, "/");
    appendDec(&out.name, &len, candidate.pin);
    out.kind = @intFromEnum(candidate.role);
    if (candidate.sink.display_port) out.kind = r4os.abi.audio_output_kind_display_port;
    out.availability = if (@atomicLoad(bool, &state.initialized, .acquire)) outputAvailability(candidate) else r4os.abi.audio_output_failed;
    if (!@atomicLoad(bool, &state.route_transition, .acquire) and @atomicLoad(i32, &state.active_output_index, .acquire) == @as(i32, @intCast(index))) out.flags = r4os.abi.audio_output_flag_active;
    out.preferred_rate = pcm.TARGET_RATE;
    out.channels = pcm.TARGET_CHANNELS;
    out.format = pcm.FORMAT_S16LE;
    return 1;
}

fn outputEpoch(raw: u64, out: *r4os.abi.AudioOutputEpoch) callconv(.c) i32 {
    const state: *State = @ptrFromInt(raw);
    if (!tryAcquireStream(state)) return r4os.abi.service_api_result_busy;
    defer releaseStream(state);
    // Topology/IDs are fixed before backend registration. Runtime HDMI rows
    // publish only in publishControlSnapshot; all runtime route attempts
    // announce a transition and advance the epoch, including failed restores.
    if (!@atomicLoad(bool, &state.initialized, .acquire) or @atomicLoad(bool, &state.shutting_down, .acquire) or
        @atomicLoad(bool, &state.route_transition, .acquire)) return r4os.abi.service_api_result_busy;
    const generation = state.catalog_epoch.current() orelse return r4os.abi.service_api_result_busy;
    out.* = .{ .generation = generation, .count = @intCast(state.output_count), .active_index = @atomicLoad(i32, &state.active_output_index, .acquire) };
    return 1;
}

fn selectOutput(raw: u64, index: u32) callconv(.c) i32 {
    const state: *State = @ptrFromInt(raw);
    if (index >= state.output_count or !@atomicLoad(bool, &state.initialized, .acquire)) return -1;
    const ctx = context(state);
    if (!acquireControl(state, &ctx)) return r4os.abi.service_api_result_busy;
    defer releaseControl(state);
    const previous = state.output_catalog[index];
    if (previous.role == .hdmi) {
        // Explicit selection verifies this physical pin now, outside the
        // stream owner. Codec programming below verifies it again as before.
        state.control_snapshot.observe(index, readHdmiSink(state, &ctx, previous.codec, previous.pin));
        if (!publishControlSnapshot(state, &ctx)) return r4os.abi.service_api_result_busy;
    }
    if (!acquireStream(state, &ctx, 100)) return r4os.abi.service_api_result_busy;
    const candidate = state.output_catalog[index];
    if (outputAvailability(candidate) != r4os.abi.audio_output_available) {
        releaseStream(state);
        return -1;
    }
    if (@atomicLoad(i32, &state.active_output_index, .acquire) == @as(i32, @intCast(index)) and state.output_path_ok) {
        @atomicStore(bool, &state.explicit_output, true, .release);
        const ready = prepareSelectedCarrier(state);
        releaseStream(state);
        return if (ready) 0 else -1;
    }
    if (!stopPlayback(state, &ctx, true)) {
        releaseStream(state);
        return -1;
    }
    @atomicStore(bool, &state.route_transition, true, .release);
    releaseStream(state);
    const switched = switchOutputCandidate(state, &ctx, candidate);
    state.catalog_epoch.advance();
    if (!acquireStream(state, &ctx, 100)) {
        @atomicStore(bool, &state.route_transition, false, .release);
        return r4os.abi.service_api_result_busy;
    }
    defer releaseStream(state);
    defer @atomicStore(bool, &state.route_transition, false, .release);
    if (!switched) return -1;
    state.lifecycle.acquireAtomic(.route);
    @atomicStore(bool, &state.explicit_output, true, .release);
    return if (prepareSelectedCarrier(state)) 0 else -1;
}

fn activeOutput(raw: u64) callconv(.c) i32 {
    const state: *State = @ptrFromInt(raw);
    if (@atomicLoad(bool, &state.route_transition, .acquire)) return -1;
    return @atomicLoad(i32, &state.active_output_index, .acquire);
}

fn writePcm(context_arg: ?*anyopaque, data: [*]const u8, len: u32, rate: u32, channels: u16, format: u16) callconv(.c) i32 {
    return writePcmInner(context_arg, data, len, rate, channels, format, null);
}

fn writePcmTracked(context_arg: ?*anyopaque, data: [*]const u8, len: u32, rate: u32, channels: u16, format: u16, receipt: *r4os.abi.AudioBackendWriteReceipt) callconv(.c) i32 {
    receipt.* = .{};
    return writePcmInner(context_arg, data, len, rate, channels, format, receipt);
}

fn writePcmInner(context_arg: ?*anyopaque, data: [*]const u8, len: u32, rate: u32, channels: u16, format: u16, receipt: ?*r4os.abi.AudioBackendWriteReceipt) i32 {
    const state: *State = @ptrCast(@alignCast(context_arg orelse return -1));
    var ctx = context(state);
    if (!acceptsPcmInput(rate, channels, format)) return setLastResult(state, r4os.abi.service_api_result_invalid);
    if (!@atomicLoad(bool, &state.present, .acquire) or !state.dma_ready) {
        logWriteRejectOnce(state, &ctx);
        return setLastResult(state, -1);
    }
    releaseCompletedWork(state, &ctx, .task);
    refreshOutputs(state, &ctx);
    if (!acquireStream(state, &ctx, 100)) return setLastResult(state, -6);
    defer releaseStream(state);
    if (@atomicLoad(bool, &state.shutting_down, .acquire)) {
        logWriteRejectOnce(state, &ctx);
        return setLastResult(state, -1);
    }
    if (@atomicLoad(bool, &state.route_transition, .acquire))
        return setLastResult(state, r4os.abi.service_api_result_busy);
    const overlapping_control = @atomicLoad(bool, &state.control_io_active, .acquire);
    if (!state.output_path_ok) return setLastResult(state, -1);
    // Initial automatic selection and a recovered stream can reach Write
    // without an explicit output-selection callback. Prime an empty HDMI
    // stream before accepting caller PCM in those paths as well.
    if (!state.playback_started and state.periods.queued == 0 and state.pcm_queue.used == 0 and
        !prepareSelectedCarrier(state)) return setLastResult(state, -1);
    if (@atomicLoad(bool, &state.silent_carrier, .acquire) and ctx.tickCount() < state.carrier_ready_tick)
        return setLastResult(state, r4os.abi.service_api_result_busy);
    const input = data[0..@as(usize, @intCast(len))];
    const output_frames = pcm.outputFrameCount(input.len, rate, channels, format);
    if (output_frames == 0) {
        state.empty_write_count += 1;
        return setLastResult(state, -2);
    }

    state.last_source_rate = rate;
    state.last_source_channels = channels;
    state.last_source_format = format;
    state.last_output_bytes = 0;
    state.last_output_buffers = 0;

    state.accepting_pcm = true;
    defer state.accepting_pcm = false;

    refreshPlaybackPosition(state, &ctx);
    fillDmaPeriods(state, &ctx);
    if (state.playback_started and bufferedPlaybackPeriods(state) >= targetPeriods(state)) {
        return setLastResult(state, r4os.abi.service_api_result_busy);
    }
    const required_capacity = output_frames * pcm.TARGET_FRAME_BYTES;
    if (required_capacity > state.pcm_queue.free(&state.pcm_queue_storage)) {
        state.queue_overflow_count += 1;
        state.dropped_frame_count +%= output_frames;
        return setLastResult(state, -3);
    }

    cancelIdleClose(state);
    state.resampler_state.beginChunk(rate, channels, format);
    var scratch: [DMA_BUFFER_BYTES]u8 = undefined;
    if (pcm.takeDirectChunk(&state.resampler_state, input, rate, channels, format, required_capacity)) |direct| {
        if (!state.pcm_queue.writeAll(&state.pcm_queue_storage, direct)) {
            state.queue_overflow_count += 1;
            return setLastResult(state, -4);
        }
        state.last_output_bytes = direct.len;
    } else while (!state.resampler_state.chunk_done) {
        const converted = pcm.convertStreamingToStereoS16(&state.resampler_state, input, rate, channels, format, &scratch);
        if (converted == 0) break;
        if (!state.pcm_queue.writeAll(&state.pcm_queue_storage, scratch[0..converted])) {
            state.queue_overflow_count += 1;
            state.dropped_frame_count +%= (required_capacity - state.last_output_bytes) / pcm.TARGET_FRAME_BYTES;
            return setLastResult(state, -4);
        }
        state.last_output_bytes += converted;
    }
    if (state.last_output_bytes == 0) {
        state.empty_write_count += 1;
        return setLastResult(state, -5);
    }

    state.converted_frame_count +%= state.last_output_bytes / pcm.TARGET_FRAME_BYTES;
    const first_frame = state.pcm_cursor.current.accepted;
    _ = state.pcm_cursor.accept(state.last_output_bytes / pcm.TARGET_FRAME_BYTES);
    state.write_count += 1;
    state.last_pcm_tick = ctx.tickCount();
    if (@atomicLoad(bool, &state.silent_carrier, .acquire) and !resumeCarrierPcm(state, &ctx)) {
        _ = recoverStream(state, &ctx, "silent carrier resume failed");
        return setLastResult(state, -1);
    }
    if (!state.playback_started and state.start_due_tick == 0)
        state.start_due_tick = state.last_pcm_tick +| msTicks(&ctx, 10);
    fillDmaPeriods(state, &ctx);
    startPlaybackIfNeeded(state);
    if (receipt) |out| {
        out.* = .{
            .flags = if (state.pcm_cursor.available) r4os.abi.audio_playback_valid else 0,
            .output_generation = state.pcm_cursor.current.output,
            .reset_generation = state.pcm_cursor.current.reset,
            .first_frame = first_frame,
            .frames = state.last_output_bytes / pcm.TARGET_FRAME_BYTES,
        };
    }
    if (overlapping_control) _ = @atomicRmw(u64, &state.pcm_during_control, .Add, 1, .monotonic);
    return setLastResult(state, 0);
}

fn stopPlaybackBackend(context_arg: ?*anyopaque) callconv(.c) i32 {
    const state: *State = @ptrCast(@alignCast(context_arg orelse return -1));
    if (@atomicLoad(bool, &state.route_transition, .acquire)) return r4os.abi.service_api_result_busy;
    var ctx = context(state);
    if (!acquireStream(state, &ctx, 100)) return setLastResult(state, -1);
    if (@atomicLoad(bool, &state.route_transition, .acquire)) {
        releaseStream(state);
        return r4os.abi.service_api_result_busy;
    }
    const drained = stopPlayback(state, &ctx, true);
    const decision = lifecycle.stopDecision(if (drained) .drained else .timeout);
    const stopped = drained or (decision.force_drop and stopPlayback(state, &ctx, false));
    const details = diagnostic_owner.enabled();
    const identity = if (details) detailIdentity(state) else close_diagnostics.Identity{ .output = 0, .reset = 0, .pci = 0 };
    releaseStream(state);
    if (!stopped) return setLastResult(state, -1);
    if (!releaseDriverWork(state, &ctx)) return setLastResult(state, -1);
    if (details) logCompletionDetails(state, &ctx, identity, "close");
    return setLastResult(state, if (decision.report_failure) -1 else 0);
}

// Pending last-stream Close owns only a drain intention, never a sleeping
// callback or a caller buffer. Actual data and work handles remain resident.
fn cancelIdleClose(state: *State) void {
    if (state.idle_close_result == .none and state.idle_close.phase == .idle) return;
    state.idle_close.reset();
    state.idle_close_result = .none;
    @atomicStore(bool, &state.idle_close_receipt, false, .release);
    state.draining = false;
    @atomicStore(bool, &state.synchronous_stop, false, .release);
}

const IdleCloseOwner = struct {
    state: *State,
    ctx: *const r4os.r4dev.DriverContext2,
    pub fn identity(self: *@This()) idle_drain.Identity {
        return .{ .output = self.state.pcm_cursor.current.output, .reset = self.state.pcm_cursor.current.reset };
    }
    pub fn now(self: *@This()) u64 {
        return self.ctx.tickCount();
    }
    pub fn tailEmpty(self: *@This()) bool {
        return self.state.pcm_queue.used == 0;
    }
    pub fn begin(self: *@This()) void {
        const s = self.state;
        if (s.playback_started or s.periods.queued != 0 or s.pcm_queue.used != 0) s.drain_count +%= 1;
        s.draining = true;
        @atomicStore(bool, &s.synchronous_stop, true, .release);
    }
    pub fn pump(self: *@This(), tail_flushed: *bool, postroll_remaining: *usize) bool {
        const s = self.state;
        if (!s.playback_started and s.periods.queued == 0 and s.pcm_queue.used == 0) return true;
        releaseCompletedWork(s, self.ctx, .task);
        refreshPlaybackPosition(s, self.ctx);
        fillDmaPeriods(s, self.ctx);
        if (!tail_flushed.*) tail_flushed.* = flushTailPeriod(s, self.ctx);
        if (tail_flushed.*) queueDrainPostroll(s, postroll_remaining);
        startPlaybackIfNeeded(s);
        return tail_flushed.* and postroll_remaining.* == 0 and s.periods.queued == 0 and s.pcm_queue.used == 0;
    }
    pub fn quiet(self: *@This()) bool {
        if (carrierEligible(self.state)) {
            if (!enterSilentCarrier(self.state)) return false;
            self.state.resampler_state.reset();
            return true;
        }
        // Every caller period and postroll is already consumed. The normal
        // analog descriptor stop therefore drops no caller PCM.
        return stopPlayback(self.state, self.ctx, false);
    }
    pub fn retire(self: *@This()) idle_drain.Retirement {
        return releaseIdleRefillWork(self.state, self.ctx);
    }
};

// This ordinary resident Work continuation advances even when the client
// disconnects. It owns no client pointer, and never borrows the refill deadline
// lane or cancels the independent HDMI control/probe owner.
fn idleCloseWork(raw: usize) callconv(.c) i32 {
    const state: *State = @ptrFromInt(raw);
    var ctx = context(state);
    if (@atomicLoad(bool, &state.shutting_down, .acquire) or @atomicLoad(bool, &state.control_quiescing, .acquire)) return 0;
    if (!tryAcquireStream(state)) return r4os.abi.driver_work_result_wait;
    if (state.idle_close_result != .pending) {
        releaseStream(state);
        return 0;
    }
    var owner = IdleCloseOwner{ .state = state, .ctx = &ctx };
    var progress = state.idle_close;
    const epoch = owner.identity();
    const started = progress.started;
    const was_draining = progress.phase == .draining;
    const result = progress.poll(&owner, msTicks(&ctx, DRAIN_WAIT_MS), msTicks(&ctx, 100), DRAIN_POSTROLL_PERIODS);
    if (was_draining and progress.phase != .draining)
        state.last_drain_wait_ticks = ctx.tickCount() -| started;
    state.idle_close = progress;
    // An owned analog descriptor reset cancelled the stored intention; this
    // private turn adopted only its checked, successful drained transition.
    state.idle_close_result = .pending;
    @atomicStore(bool, &state.idle_close_receipt, true, .release);
    if (result == .pending) {
        @atomicStore(bool, &state.synchronous_stop, true, .release);
        releaseStream(state);
        return r4os.abi.driver_work_result_wait;
    }
    state.draining = false;
    @atomicStore(bool, &state.synchronous_stop, false, .release);
    if (result != .complete) {
        if (result == .drain_timeout) {
            state.drain_timeout_count +%= 1;
            noteHdaWarn(state, &ctx, "drain timeout");
        }
        if (result != .changed and epoch.output == owner.identity().output and epoch.reset == owner.identity().reset)
            _ = stopPlayback(state, &ctx, false);
        state.idle_close_result = .failed;
        @atomicStore(bool, &state.idle_close_receipt, true, .release);
        releaseStream(state);
        return 0;
    }
    state.idle_close_epoch = owner.identity();
    state.idle_close_result = .success;
    const details = diagnostic_owner.enabled();
    const identity = if (details) detailIdentity(state) else close_diagnostics.Identity{ .output = 0, .reset = 0, .pci = 0 };
    releaseStream(state);
    if (details) logCompletionDetails(state, &ctx, identity, "close");
    return 0;
}

fn detailIdentity(state: *const State) close_diagnostics.Identity {
    return .{
        .output = state.pcm_cursor.current.output,
        .reset = state.pcm_cursor.current.reset,
        .pci = (@as(u32, state.info.bus) << 8) | (@as(u32, state.info.device) << 3) | state.info.function,
    };
}

fn sameDetailEpoch(state: *const State, expected: close_diagnostics.Identity) bool {
    const current = detailIdentity(state);
    return current.output == expected.output and current.reset == expected.reset and current.pci == expected.pci;
}

// Keep the copied snapshot and formatting buffers out of a normal Close frame.
// The diagnostic permit is acquired with no stream owner held. Revalidate the
// exact event after reacquiring that owner; never label a newer route as Close.
noinline fn logCompletionDetails(state: *State, ctx: *const r4os.r4dev.DriverContext2, expected: close_diagnostics.Identity, phase: []const u8) void {
    const ticket = diagnostic_owner.begin(ctx, msTicks(ctx, 100)) orelse return;
    defer _ = ticket.release(ctx);
    if (!acquireStream(state, ctx, 100)) {
        ctx.logWarn("HDA.DIAG requested details unavailable: stream owner");
        return;
    }
    if (!sameDetailEpoch(state, expected) or @atomicLoad(bool, &state.route_transition, .acquire) or state.stream_desc_base == 0) {
        releaseStream(state);
        ctx.logWarn("HDA.DIAG requested details unavailable: changed output epoch");
        return;
    }
    const snapshot = CloseSnapshot.capture(state, read32(state.stream_desc_base + SD_CTL));
    var captured_identity = expected;
    captured_identity.tick = ctx.tickCount();
    releaseStream(state);
    var emitter = close_diagnostics.Emitter(r4os.r4dev.DriverContext2).begin(ctx, ticket, captured_identity, phase);
    logControlSummary(&snapshot, &emitter);
    logControllerSelectionEvidence(&snapshot, &emitter);
    logDiagnosticCore(&snapshot, &emitter);
    logDiagnosticRuntime(&snapshot, &emitter, phase);
    logIdleSummary(&snapshot, &emitter);
    logCarrierSummary(&snapshot, &emitter);
    _ = emitter.finish();
}

fn idlePlaybackBackend(context_arg: ?*anyopaque) callconv(.c) i32 {
    const state: *State = @ptrCast(@alignCast(context_arg orelse return -1));
    var ctx = context(state);
    if (!tryAcquireStream(state)) return r4os.abi.service_api_result_busy;
    defer releaseStream(state);
    if (@atomicLoad(bool, &state.route_transition, .acquire)) return r4os.abi.service_api_result_busy;
    var owner = IdleCloseOwner{ .state = state, .ctx = &ctx };
    if (!state.completion_reap_gate.tryClaim(.task)) return r4os.abi.service_api_result_busy;
    defer state.completion_reap_gate.release();
    const stored = &state.work_handles[WORK_HANDLE_CAPACITY + 4];
    const handle = @atomicLoad(u32, stored, .acquire);
    if (handle != 0) {
        var status: r4os.abi.DriverCompletionStatus = .{};
        const status_rc = ctx.completionStatus(handle, &status);
        if (status_rc != 0 or (status.state != r4os.abi.driver_work_state_completed and status.state != r4os.abi.driver_work_state_cancelled)) {
            return if (status_rc == 0) r4os.abi.service_api_result_busy else setLastResult(state, -1);
        }
        if (ctx.completionRelease(handle) != 0) {
            return r4os.abi.service_api_result_busy;
        }
        @atomicStore(u32, stored, 0, .release);
        syncWorkOwnership(state);
        const result = state.idle_close_result;
        const same_epoch = state.idle_close_epoch.output == owner.identity().output and state.idle_close_epoch.reset == owner.identity().reset;
        cancelIdleClose(state);
        if (result != .none)
            return setLastResult(state, if (result == .success and status.state == r4os.abi.driver_work_state_completed and status.result == 0 and same_epoch) 0 else -1);
    }
    // Deadline begins before Work submission, including any queue delay.
    state.idle_close_result = .pending;
    @atomicStore(bool, &state.idle_close_receipt, true, .release);
    state.idle_close.start(&owner, msTicks(&ctx, DRAIN_WAIT_MS), DRAIN_POSTROLL_PERIODS);
    var new_handle: u32 = 0;
    if (ctx.workSubmit(idleCloseWork, @intFromPtr(state), r4os.abi.driver_work_flag_continuation, &new_handle) != 0 or new_handle == 0) {
        cancelIdleClose(state);
        return r4os.abi.service_api_result_busy;
    }
    @atomicStore(u32, stored, new_handle, .release);
    state.lifecycle.acquireAtomic(.work);
    return r4os.abi.service_api_result_busy;
}

fn carrierEligible(state: *State) bool {
    return state.dma_ready and state.output_path_ok and state.output.role == .hdmi and
        !state.output.sink.display_port and state.output.sink.availability == .ready and
        @atomicLoad(i32, &state.active_output_index, .acquire) >= 0 and
        !@atomicLoad(bool, &state.shutting_down, .acquire);
}

fn prepareSelectedCarrier(state: *State) bool {
    if (!carrierEligible(state) or state.playback_started) return true;
    return enterSilentCarrier(state);
}

fn enterSilentCarrier(state: *State) bool {
    if (!carrierEligible(state) or state.periods.queued != 0 or state.pcm_queue.used != 0) return false;
    if (@atomicLoad(bool, &state.silent_carrier, .acquire)) return true;
    const control = read32(state.stream_desc_base + SD_CTL);
    if (!state.playback_started) {
        if ((control & SD_CTL_RUN) != 0 or !prepareStreamStartControl(state)) return false;
        clearStreamBuffers(state);
        state.carrier_starts +%= 1;
        const ctx = context(state);
        state.carrier_ready_tick = ctx.tickCount() +| msTicks(&ctx, CARRIER_ACQUIRE_MS);
    } else if ((control & SD_CTL_RUN) == 0) return false;
    // A drained ring has already cleared every consumed caller period.
    // Keep RUN, CBL, LVI and BDL intact. Only completion IRQs are disabled;
    // actual FIFO/descriptor errors still have their interrupt path.
    dmaBarrier();
    @atomicStore(bool, &state.silent_carrier, true, .release);
    write32(state.stream_desc_base + SD_CTL, streamControlBase(state) | SD_CTL_RUN | SD_CTL_FEIE | SD_CTL_DEIE);
    write8(state.stream_desc_base + SD_STS, SD_STS_BCIS);
    if ((read32(state.stream_desc_base + SD_CTL) & SD_CTL_RUN) == 0) {
        @atomicStore(bool, &state.silent_carrier, false, .release);
        return false;
    }
    state.playback_started = false;
    state.periods.reset();
    state.idle_parked = false;
    state.tail_start_pending = false;
    state.start_due_tick = 0;
    resetPositionTracking(state);
    state.carrier_entries +%= 1;
    return true;
}

fn resumeCarrierPcm(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    const control = read32(state.stream_desc_base + SD_CTL);
    const status = read8(state.stream_desc_base + SD_STS);
    if ((control & SD_CTL_RUN) == 0 or (status & (SD_STS_FIFOE | SD_STS_DESE)) != 0) return false;
    const lpib = read32(state.stream_desc_base + SD_LPIB);
    const choice = stream_hardware.choosePosition(if (state.position_dma_degraded) null else readPositionDma(state), lpib, state.stream_total_bytes, POSITION_SKEW_BYTES, false);
    if (!choice.valid) return false;
    updatePositionSource(state, ctx, choice);
    const current = (@as(usize, choice.position) / DMA_BUFFER_BYTES) % DMA_BUFFER_COUNT;
    if (!state.periods.resumeSilent(current, CARRIER_LEAD_PERIODS)) return false;
    resetPositionTracking(state);
    _ = state.position_progress.observe(ctx.tickCount(), choice.position, state.stream_total_bytes, POSITION_SKEW_BYTES, msTicks(ctx, DMA_WINDOW_MS));
    state.playback_started = true;
    @atomicStore(bool, &state.silent_carrier, false, .release);
    state.carrier_resumes +%= 1;
    state.carrier_lead_periods +%= CARRIER_LEAD_PERIODS;
    write8(state.stream_desc_base + SD_STS, SD_STS_BCIS);
    write32(state.stream_desc_base + SD_CTL, streamControlBase(state) | SD_CTL_RUN | SD_CTL_IRQ_ENABLE);
    return true;
}

fn logControlSummary(state: anytype, ctx: anytype) void {
    var line: [if (@TypeOf(ctx.*) == r4os.r4dev.DriverContext2) 240 else close_diagnostics.max_body_bytes:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.CONTROL polls=");
    appendDec(&line, &len, @atomicLoad(u64, &state.control_polls, .acquire));
    appendText(&line, &len, " published=");
    appendDec(&line, &len, @atomicLoad(u64, &state.control_publications, .acquire));
    appendText(&line, &len, " revoked=");
    appendDec(&line, &len, @atomicLoad(u64, &state.control_invalidations, .acquire));
    appendText(&line, &len, " pcm=");
    appendDec(&line, &len, @atomicLoad(u64, &state.pcm_during_control, .acquire));
    appendText(&line, &len, " refill=");
    appendDec(&line, &len, @atomicLoad(u64, &state.refill_during_control, .acquire));
    appendText(&line, &len, " parked=");
    appendDec(&line, &len, @atomicLoad(u64, &state.refill_contended, .acquire));
    appendText(&line, &len, " wakes=");
    appendDec(&line, &len, @atomicLoad(u64, &state.refill_release_wakes, .acquire));
    logLine(ctx, &line, len);
    len = 0;
    appendText(&line, &len, "HDA.COOP turns=");
    appendDec(&line, &len, @atomicLoad(u64, &state.control_steps, .acquire));
    appendText(&line, &len, " continues=");
    appendDec(&line, &len, @atomicLoad(u64, &state.control_continuations, .acquire));
    appendText(&line, &len, " max-verbs=");
    appendDec(&line, &len, @atomicLoad(u64, &state.control_max_verbs, .acquire));
    appendText(&line, &len, " limit=16 ring-burst=64");
    logLine(ctx, &line, len);
}

fn logCarrierSummary(state: anytype, ctx: anytype) void {
    var line: [if (@TypeOf(ctx.*) == r4os.r4dev.DriverContext2) 240 else close_diagnostics.max_body_bytes:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.CARRIER quiet=");
    appendDec(&line, &len, @intFromBool(@atomicLoad(bool, &state.silent_carrier, .acquire)));
    appendText(&line, &len, " starts=");
    appendDec(&line, &len, state.carrier_starts);
    appendText(&line, &len, " entries=");
    appendDec(&line, &len, state.carrier_entries);
    appendText(&line, &len, " resumes=");
    appendDec(&line, &len, state.carrier_resumes);
    appendText(&line, &len, " lead=");
    appendDec(&line, &len, state.carrier_lead_periods);
    appendText(&line, &len, " ctl=");
    appendHex(&line, &len, state.carrier_control, 6);
    logLine(ctx, &line, len);
}

fn shutdownBackend(context_arg: ?*anyopaque) callconv(.c) i32 {
    const state: *State = @ptrCast(@alignCast(context_arg orelse return -1));
    var ctx = context(state);
    return setLastResult(state, if (shutdownHardware(state, &ctx)) 0 else -1);
}

fn backendStatus(context_arg: ?*anyopaque, out: *r4os.abi.AudioBackendStatus2) callconv(.c) i32 {
    const state: *State = @ptrCast(@alignCast(context_arg orelse return -1));
    out.* = .{};
    const ctx = context(state);
    releaseCompletedWork(state, &ctx, .task);
    refreshOutputs(state, &ctx);
    // Busy observations have no payload contract. Keep the actual status
    // copy and route observation coherent under the existing stream owner.
    if (!tryAcquireStream(state)) return r4os.abi.service_api_result_busy;
    defer releaseStream(state);
    if (@atomicLoad(bool, &state.route_transition, .acquire)) return r4os.abi.service_api_result_busy;
    if (@atomicLoad(bool, &state.present, .acquire) and state.dma_ready) {
        refreshPlaybackPosition(state, &ctx);
        fillDmaPeriods(state, &ctx);
        startPlaybackIfNeeded(state);
    }
    out.* = .{
        .active = if (!@atomicLoad(bool, &state.route_transition, .acquire) and @atomicLoad(bool, &state.present, .acquire) and state.backend_registered and state.dma_ready and state.output_path_ok) 1 else 0,
        .writes = state.write_count,
        .underruns = state.underrun_count,
        .errors = @atomicLoad(u64, &state.error_count, .acquire) + @atomicLoad(u64, &state.timeout_count, .acquire) + @atomicLoad(u64, &state.fifo_error_count, .acquire) + @atomicLoad(u64, &state.descriptor_error_count, .acquire) + state.position_recovery_count + state.queue_overflow_count + state.drain_timeout_count + state.refill_timeout_count + @atomicLoad(u64, &state.irq_work_dropped, .acquire),
        .last_result = state.last_result,
        .reserved = 0,
        .refills = state.refill_count,
        .silence_refills = state.silence_refill_count,
        .buffer_bytes = @intCast(state.stream_total_bytes),
        .queued_buffers = @intCast(state.periods.queued),
        .last_buffer_bytes = @intCast(state.last_output_bytes),
    };
    return 0;
}

fn backendPlayback(context_arg: ?*anyopaque, out: *r4os.abi.AudioBackendPlayback) callconv(.c) i32 {
    const state: *State = @ptrCast(@alignCast(context_arg orelse return -1));
    out.* = .{};
    if (!tryAcquireStream(state)) return r4os.abi.service_api_result_busy;
    defer releaseStream(state);
    if (@atomicLoad(bool, &state.route_transition, .acquire)) return r4os.abi.service_api_result_busy;
    const ctx = context(state);
    if (state.dma_ready) refreshPlaybackPosition(state, &ctx);
    const cursor = &state.pcm_cursor;
    out.* = .{
        .flags = (if (cursor.available and state.dma_ready and state.output_path_ok) r4os.abi.audio_playback_valid else @as(u32, 0)) |
            (if (cursor.previous_valid) r4os.abi.audio_playback_previous_valid else @as(u32, 0)) |
            (if (state.playback_started) r4os.abi.audio_playback_running else @as(u32, 0)) |
            (if (@atomicLoad(bool, &state.silent_carrier, .acquire)) r4os.abi.audio_playback_quiet else @as(u32, 0)),
        .output_generation = cursor.current.output,
        .reset_generation = cursor.current.reset,
        .accepted_frames = cursor.current.accepted,
        .dma_frames = cursor.current.submitted,
        .consumed_frames = cursor.current.consumed,
        .previous_output_generation = cursor.previous.output,
        .previous_reset_generation = cursor.previous.reset,
        .previous_accepted_frames = cursor.previous.accepted,
        .previous_dma_frames = cursor.previous.submitted,
        .previous_consumed_frames = cursor.previous.consumed,
        .max_queue_frames = @intCast(targetPeriods(state) * playback_cursor.period_frames),
    };
    return 0;
}

fn backendFlow(context_arg: ?*anyopaque, flow: *const r4os.abi.AudioBackendFlow) callconv(.c) i32 {
    const state: *State = @ptrCast(@alignCast(context_arg orelse return -1));
    if (flow.version != 1 or flow.size != @sizeOf(r4os.abi.AudioBackendFlow) or flow.reserved != 0 or
        (flow.flags & ~r4os.abi.audio_flow_continuous) != 0) return r4os.abi.service_api_result_invalid;
    if ((flow.flags & r4os.abi.audio_flow_continuous) != 0 and
        (flow.source_due_ns == 0 or flow.low_water_frames == 0 or flow.low_water_frames >= flow.high_water_frames or
            flow.high_water_frames > BUFFER_TARGET_PERIODS * playback_cursor.period_frames)) return r4os.abi.service_api_result_invalid;
    if (!tryAcquireStream(state)) return r4os.abi.service_api_result_busy;
    defer releaseStream(state);
    if (flow.output_generation != 0 and flow.output_generation != state.pcm_cursor.current.output) return r4os.abi.service_api_result_invalid;
    state.source_flow = flow.*;
    return 0;
}

fn targetPeriods(state: *const State) usize {
    if ((state.source_flow.flags & r4os.abi.audio_flow_continuous) == 0) return BUFFER_TARGET_PERIODS;
    return @max(1, (@as(usize, state.source_flow.high_water_frames) + playback_cursor.period_frames - 1) / playback_cursor.period_frames);
}

fn fillDmaPeriods(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    if (@atomicLoad(bool, &state.silent_carrier, .acquire)) return;
    while (state.pcm_queue.used >= DMA_BUFFER_BYTES) {
        state.idle_postroll.reset();
        const slot = state.periods.nextWritable() orelse break;

        const out = dmaSlice(state, slot) orelse break;
        if (!state.pcm_queue.readExact(&state.pcm_queue_storage, out)) break;
        if (!state.periods.commit(slot)) break;
        if (!state.pcm_cursor.submit(slot, playback_cursor.period_frames)) state.pcm_cursor.available = false;
        state.last_output_buffers += 1;
        state.refill_count +%= 1;
    }
    // Both a first short tone and a parked stream lack a completion IRQ.
    // The core's delayed progress callback supplies this observation. Adjacent
    // writes may combine, but never postpone the first pending start deadline.
    if (!state.playback_started and !state.accepting_pcm and !state.draining and
        state.start_due_tick != 0 and ctx.tickCount() >= state.start_due_tick)
    {
        if (state.pcm_queue.used > 0 and state.pcm_queue.used < DMA_BUFFER_BYTES and commitTailPeriod(state)) {
            state.idle_tail_count +%= 1;
        }
        if (state.periods.queued != 0) state.tail_start_pending = true;
    }
}

fn bufferedPlaybackPeriods(state: *State) usize {
    const queued_bytes = state.periods.queued * DMA_BUFFER_BYTES + state.pcm_queue.used;
    return (queued_bytes + DMA_BUFFER_BYTES - 1) / DMA_BUFFER_BYTES;
}

fn flushTailPeriod(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    if (state.pcm_queue.used == 0) return true;
    refreshPlaybackPosition(state, ctx);
    return commitTailPeriod(state);
}

fn commitTailPeriod(state: *State) bool {
    if (state.pcm_queue.used == 0) return true;
    const slot = state.periods.nextWritable() orelse return false;
    const out = dmaSlice(state, slot) orelse return false;
    @memset(out, 0);
    const copied = state.pcm_queue.readAvailable(&state.pcm_queue_storage, out);
    if (copied == 0 or !state.periods.commit(slot)) return false;
    if (!state.pcm_cursor.submit(slot, copied / pcm.TARGET_FRAME_BYTES)) state.pcm_cursor.available = false;
    state.idle_postroll.reset();
    state.tail_padding_frames +%= (DMA_BUFFER_BYTES - copied) / pcm.TARGET_FRAME_BYTES;
    state.last_output_buffers += 1;
    state.refill_count +%= 1;
    return true;
}

fn queueDrainPostroll(state: *State, remaining: *usize) void {
    while (remaining.* != 0) {
        const slot = state.periods.nextWritable() orelse return;
        const out = dmaSlice(state, slot) orelse return;
        @memset(out, 0);
        if (!state.periods.commit(slot)) return;
        state.pcm_cursor.silence(slot);
        remaining.* -= 1;
        state.drain_postroll_period_count +%= 1;
        state.refill_count +%= 1;
    }
}

fn updateStreamStatus(state: *State) void {
    if (state.stream_desc_base == 0) return;
    state.stream_ctl_last = read32(state.stream_desc_base + SD_CTL);
    state.stream_sts_last = read8(state.stream_desc_base + SD_STS);
    state.stream_lpib_last = read32(state.stream_desc_base + SD_LPIB);
}

fn refreshPlaybackPosition(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    if (!state.playback_started or state.stream_total_bytes == 0) return;
    state.poll_count +%= 1;
    const now = ctx.tickCount();
    const lpib = read32(state.stream_desc_base + SD_LPIB);
    state.stream_lpib_observed = lpib;
    const dma_position = readPositionDma(state);
    if (dma_position) |position| state.position_dma_observed = position;
    const choice = stream_hardware.choosePosition(
        if (state.position_dma_degraded) null else dma_position,
        lpib,
        state.stream_total_bytes,
        POSITION_SKEW_BYTES,
        false,
    );
    if (!choice.valid) {
        recoverPositionFailure(state, ctx, "invalid DMA and LPIB position", .invalid_position);
        return;
    }
    updatePositionSource(state, ctx, choice);

    const elapsed = if (state.position_progress.initialized)
        now -| state.position_progress.last_observation_tick
    else
        0;
    const max_advance = stream_hardware.maxPlausibleAdvance(
        elapsed,
        ctx.timerFrequency(),
        HARDWARE_BYTES_PER_SECOND,
        POSITION_SKEW_BYTES,
        state.stream_total_bytes,
    );
    const was_initialized = state.position_progress.initialized;
    const progress = state.position_progress.observe(
        now,
        choice.position,
        state.stream_total_bytes,
        max_advance,
        msTicks(ctx, DMA_WINDOW_MS),
    );
    if (progress.failure != .none) {
        recoverPositionFailure(state, ctx, switch (progress.failure) {
            .frozen => "stream position frozen",
            .impossible_jump => "impossible stream position jump",
            .invalid_position => "stream position outside CBL",
            .none => "stream position failure",
        }, progress.failure);
        return;
    }
    if (!was_initialized or progress.moved) {
        state.position_observed_tick = now;
        state.position_tick_valid = true;
    }

    const old_current = state.periods.current;
    const current = (@as(usize, choice.position) / @as(usize, state.stream_buffer_bytes)) % DMA_BUFFER_COUNT;
    const advance = state.periods.advance(current);
    state.pcm_cursor.observe(old_current, advance.periods, current, (@as(usize, choice.position) % DMA_BUFFER_BYTES) / pcm.TARGET_FRAME_BYTES);
    if (advance.periods == 0) return;

    var slot = old_current;
    var cleared: usize = 0;
    while (cleared < advance.periods) : (cleared += 1) {
        if (dmaSlice(state, slot)) |out| @memset(out, 0);
        slot = (slot + 1) % DMA_BUFFER_COUNT;
    }

    const completion = stream_ring.afterAdvance(advance, state.periods.queued, state.pcm_queue.used, DMA_BUFFER_BYTES, state.draining);
    if (completion.underruns > 0) {
        const first_underrun = state.underrun_count == 0;
        state.underrun_count +%= completion.underruns;
        state.silence_refill_count +%= completion.underruns;
        state.underrun_active = true;
        state.last_error = "stream underrun";
        if (first_underrun) ctx.logWarn("HDA.R4D first stream underrun");
    } else {
        state.underrun_active = false;
    }
    if (completion.tail and !state.accepting_pcm) {
        if (commitTailPeriod(state)) {
            state.idle_tail_count +%= 1;
        } else {
            _ = @atomicRmw(u64, &state.error_count, .Add, 1, .monotonic);
            state.last_error = "idle tail commit failed";
        }
    }
    if (state.idle_postroll.observe(completion.park and state.periods.queued == 0 and state.pcm_queue.used == 0, advance.periods, DRAIN_POSTROLL_PERIODS)) {
        _ = parkEmptyPlayback(state, ctx);
    }
}

fn parkEmptyPlayback(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    if (!state.playback_started or state.periods.queued != 0) return false;
    if (carrierEligible(state)) return enterSilentCarrier(state);
    // Stop DMA and completion IRQs before resetting ownership. Keep the
    // source queue and resampler phase belonging to the open logical stream.
    if (!resetStreamDescriptor(state, ctx)) {
        _ = @atomicRmw(u64, &state.error_count, .Add, 1, .monotonic);
        _ = recoverStream(state, ctx, "idle descriptor reset failed");
        return false;
    }
    clearStreamBuffers(state);
    programStreamDescriptorRegisters(state);
    state.playback_started = false;
    state.periods.reset();
    state.idle_parked = true;
    state.idle_stop_count +%= 1;
    updateStreamStatus(state);
    return true;
}

fn readPositionDma(state: *State) ?u32 {
    if (!state.position_dma_enabled or state.position_dma.virt_addr == 0) return null;
    const offset: usize = state.position_dma_entry_offset;
    if (offset + 4 > @as(usize, state.position_dma_bytes)) return null;
    dmaBarrier();
    const ptr: *volatile u32 = @ptrFromInt(state.position_dma.virt_addr + offset);
    return ptr.*;
}

fn updatePositionSource(state: *State, ctx: *const r4os.r4dev.DriverContext2, choice: stream_hardware.PositionChoice) void {
    state.position_source = choice.source;
    if (state.position_dma_degraded) return;
    state.position_degradation = choice.degradation;
    switch (choice.degradation) {
        .none => state.position_failure_streak = 0,
        .source_mismatch => {
            state.position_source_mismatch_count +%= 1;
            state.position_fallback_count +%= 1;
            state.position_failure_streak +|= 1;
        },
        .dma_invalid => {
            state.position_dma_invalid_count +%= 1;
            state.position_fallback_count +%= 1;
            state.position_failure_streak +|= 1;
        },
        .lpib_invalid => {
            state.position_lpib_invalid_count +%= 1;
            state.position_failure_streak = 0;
        },
        .dma_unavailable => state.position_failure_streak = 0,
        .both_invalid => {},
    }
    if (state.position_dma_enabled and state.position_failure_streak >= POSITION_FAILURE_LIMIT) {
        state.position_dma_degraded = true;
        state.position_source = .lpib;
        ctx.logWarn("HDA.R4D DMA position degraded; using LPIB");
    }
}

fn recoverPositionFailure(
    state: *State,
    ctx: *const r4os.r4dev.DriverContext2,
    reason: [*:0]const u8,
    failure: stream_hardware.ProgressFailure,
) void {
    switch (failure) {
        .frozen => state.position_freeze_count +%= 1,
        .impossible_jump => state.position_jump_count +%= 1,
        .invalid_position => state.position_dma_invalid_count +%= 1,
        .none => {},
    }
    state.position_recovery_count +%= 1;
    state.last_error = reason;
    if (!recoverStream(state, ctx, reason)) _ = @atomicRmw(u64, &state.error_count, .Add, 1, .monotonic);
}

fn startPlaybackIfNeeded(state: *State) void {
    if (@atomicLoad(bool, &state.silent_carrier, .acquire)) return;
    if (state.playback_started or !state.output_path_ok) return;
    if (!stream_ring.readyToStart(state.periods.queued, PREFILL_PERIODS, state.draining or state.tail_start_pending)) return;
    // A receiver can appear after descriptor setup with an unused stream0.
    // Confirm the live converter's tag while stopped, before asserting RUN.
    if (!prepareStreamStartControl(state) or !state.periods.start(0)) return;
    resetPositionTracking(state);
    clearPositionDmaEntry(state);
    write32(state.stream_desc_base + SD_CTL, streamControlBase(state) | SD_CTL_IRQ_ENABLE | SD_CTL_RUN);
    state.playback_started = true;
    if (state.idle_parked) state.idle_resume_count +%= 1;
    state.idle_parked = false;
    state.tail_start_pending = false;
    state.start_due_tick = 0;
    state.start_count += 1;
    updateStreamStatus(state);
}

fn drainPlayback(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    if (!state.playback_started and state.periods.queued == 0 and state.pcm_queue.used == 0) return true;
    state.drain_count += 1;
    state.draining = true;
    const start_tick = ctx.tickCount();
    const deadline = start_tick + msTicks(ctx, DRAIN_WAIT_MS);
    var tail_flushed = state.pcm_queue.used == 0;
    var postroll_remaining = DRAIN_POSTROLL_PERIODS;
    var drained = false;
    while (ctx.tickCount() <= deadline) {
        releaseCompletedWork(state, ctx, .task);
        refreshPlaybackPosition(state, ctx);
        fillDmaPeriods(state, ctx);
        if (!tail_flushed) tail_flushed = flushTailPeriod(state, ctx);
        if (tail_flushed) queueDrainPostroll(state, &postroll_remaining);
        startPlaybackIfNeeded(state);
        if ((read32(state.stream_desc_base + SD_CTL) & SD_CTL_RUN) == 0) {
            drained = postroll_remaining == 0 and state.periods.queued == 0 and state.pcm_queue.used == 0;
            break;
        }
        if (tail_flushed and postroll_remaining == 0 and state.periods.queued == 0 and state.pcm_queue.used == 0) {
            drained = true;
            break;
        }
        ctx.waitTicks(1);
    }
    state.draining = false;
    state.last_drain_wait_ticks = ctx.tickCount() - start_tick;
    if (!drained) {
        state.drain_timeout_count += 1;
        noteHdaWarn(state, ctx, "drain timeout");
    }
    return drained;
}

fn stopPlayback(state: *State, ctx: *const r4os.r4dev.DriverContext2, drain: bool) bool {
    cancelIdleClose(state);
    if (!state.dma_ready or state.stream_desc_base == 0) return true;
    // The stream owner advances DMA itself through Drain and descriptor reset.
    // A contended deadline worker must not immediately resubmit while this
    // owner sleeps: that loop can starve Close and its own drain deadline.
    // IRQs still acknowledge/latch hardware state; pending work can finish.
    @atomicStore(bool, &state.synchronous_stop, true, .release);
    defer @atomicStore(bool, &state.synchronous_stop, false, .release);
    if (state.idle_parked and state.periods.queued == 0 and state.pcm_queue.used == 0) {
        state.resampler_state.reset();
        state.idle_parked = false;
        state.tail_start_pending = false;
        state.start_due_tick = 0;
        state.draining = false;
        state.stop_count += 1;
        return true;
    }
    if (drain) {
        if (!drainPlayback(state, ctx)) return false;
    } else {
        state.dropped_frame_count +%= state.pcm_queue.used / pcm.TARGET_FRAME_BYTES;
        state.dropped_frame_count +%= state.periods.queued * (DMA_BUFFER_BYTES / pcm.TARGET_FRAME_BYTES);
        state.draining = false;
    }
    const control = read32(state.stream_desc_base + SD_CTL);
    write32(state.stream_desc_base + SD_CTL, control & ~SD_CTL_RUN);
    if (!waitRunClear(state, ctx)) {
        _ = @atomicRmw(u64, &state.error_count, .Add, 1, .monotonic);
        return recoverStream(state, ctx, "stop timeout");
    }
    write8(state.stream_desc_base + SD_STS, SD_STS_CLEAR);
    if (!resetStreamDescriptor(state, ctx)) {
        _ = @atomicRmw(u64, &state.error_count, .Add, 1, .monotonic);
        noteHdaWarn(state, ctx, "stop descriptor reset failed");
    } else {
        clearStreamBuffers(state);
        programBdl(state);
        programStreamDescriptorRegisters(state);
    }
    state.playback_started = false;
    resetPositionTracking(state);
    state.periods.reset();
    state.pcm_queue.clear();
    state.resampler_state.reset();
    state.idle_parked = false;
    state.tail_start_pending = false;
    state.start_due_tick = 0;
    state.stop_count += 1;
    updateStreamStatus(state);
    return true;
}

fn recoverStream(state: *State, ctx: *const r4os.r4dev.DriverContext2, reason: [*:0]const u8) bool {
    if (!state.dma_ready) return false;
    state.stream_recovery_count += 1;
    state.last_recovery = reason;
    state.playback_started = false;
    state.idle_parked = false;
    state.tail_start_pending = false;
    state.start_due_tick = 0;
    resetPositionTracking(state);
    state.dropped_frame_count +%= state.pcm_queue.used / pcm.TARGET_FRAME_BYTES;
    state.dropped_frame_count +%= state.periods.queued * (DMA_BUFFER_BYTES / pcm.TARGET_FRAME_BYTES);
    if (!resetStreamDescriptor(state, ctx)) {
        state.dma_fail_count += 1;
        noteHdaWarn(state, ctx, "stream recovery reset failed");
        return false;
    }
    clearStreamBuffers(state);
    programBdl(state);
    programStreamDescriptorRegisters(state);
    state.periods.reset();
    state.pcm_queue.clear();
    state.resampler_state.reset();
    updateStreamStatus(state);
    return true;
}

fn shutdownHardware(state: *State, ctx: *const r4os.r4dev.DriverContext2) bool {
    @atomicStore(i32, &state.active_output_index, -1, .release);
    @atomicStore(bool, &state.shutting_down, true, .release);
    @atomicStore(bool, &state.present, false, .release);
    if (!acquireControl(state, ctx)) return false;
    defer releaseControl(state);
    const failed_stage = state.failed_stage;
    state.stage = .teardown;

    if (!hasHardwareResources(state)) {
        @atomicStore(bool, &state.initialized, false, .release);
        state.stage = if (failed_stage == .none) .none else .failed;
        return true;
    }

    const details = diagnostic_owner.enabled();
    var detail_identity: close_diagnostics.Identity = undefined;
    var stopped = true;
    {
        if (!acquireStream(state, ctx, 100)) {
            noteHdaWarn(state, ctx, "shutdown stream lock timeout");
            return false;
        }
        const drained = stopPlayback(state, ctx, true);
        const decision = lifecycle.stopDecision(if (drained) .drained else .timeout);
        stopped = drained or (decision.force_drop and stopPlayback(state, ctx, false));
        disableInterrupts(state);
        if (details) detail_identity = detailIdentity(state);
        releaseStream(state);
    }
    if (!stopped) {
        noteHdaWarn(state, ctx, "shutdown forced stop failed");
        return false;
    }
    if (!unregisterInterrupts(state, ctx)) {
        noteHdaWarn(state, ctx, "shutdown MSI disable failed");
        return false;
    }
    if (!releaseDriverWork(state, ctx)) {
        noteHdaWarn(state, ctx, "shutdown work quiesce failed");
        return false;
    }
    if (details) logCompletionDetails(state, ctx, detail_identity, "shutdown");
    logPlaybackSummary(state, ctx);
    if (state.stream_desc_base != 0) {
        write32(state.stream_desc_base + SD_CTL, read32(state.stream_desc_base + SD_CTL) & ~SD_CTL_RUN);
        write8(state.stream_desc_base + SD_STS, SD_STS_CLEAR);
    }
    shutdownPositionDma(state, ctx);
    clearStreamBuffers(state);

    if (state.stream_dma.phys_addr != 0) {
        ctx.freeDmaRegion(&state.stream_dma);
        state.stream_dma = .{};
    }
    if (state.stream_bdl.phys_addr != 0) {
        ctx.freeDmaRegion(&state.stream_bdl);
        state.stream_bdl = .{};
    }
    _ = state.lifecycle.releaseAtomic(.stream_dma);
    state.stream_desc_index = 0xFF;
    state.stream_desc_total = 0;
    state.stream_desc_bidirectional = false;
    state.stream_desc_offset = 0;
    state.stream_desc_base = 0;
    state.stream_buffer_count = 0;
    state.stream_buffer_bytes = 0;
    state.stream_total_bytes = 0;
    state.stream_format = 0;

    if (state.output_path_ok and !deactivateOutputCandidate(state, state.output)) {
        noteHdaWarn(state, ctx, "shutdown route deactivate failed");
    }
    clearOutputPath(state);
    _ = state.lifecycle.releaseAtomic(.route);
    if (!cleanupControllerCandidate(state, ctx, true)) {
        noteHdaWarn(state, ctx, "shutdown controller cleanup failed");
        return false;
    }
    @atomicStore(bool, &state.initialized, false, .release);
    state.dma_ready = false;
    state.playback_started = false;
    state.periods.reset();
    state.pcm_queue.clear();
    state.resampler_state.reset();
    state.stage = if (failed_stage == .none) .none else .failed;
    return true;
}

fn hasHardwareResources(state: *State) bool {
    if (@atomicLoad(bool, &state.initialized, .acquire) or state.info.vendor_id != 0 or state.mmio.virt_addr != 0 or
        state.corb.phys_addr != 0 or state.rirb.phys_addr != 0 or
        state.stream_bdl.phys_addr != 0 or state.stream_dma.phys_addr != 0 or state.position_dma.phys_addr != 0 or
        state.irq_registered or state.irq_mode != 0 or @atomicLoad(bool, &state.work_pending, .acquire))
        return true;
    for (&state.work_handles) |*stored| {
        if (@atomicLoad(u32, stored, .acquire) != 0) return true;
    }
    return false;
}

fn tryAcquireStream(state: *State) bool {
    return !@atomicRmw(bool, &state.stream_lock, .Xchg, true, .acq_rel);
}

fn acquireStream(state: *State, ctx: *const r4os.r4dev.DriverContext2, timeout_ms: u64) bool {
    if (tryAcquireStream(state)) return true;
    const span = msTicks(ctx, timeout_ms);
    const deadline = ctx.tickCount() +| span;
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(span +| 8, .task);
    while (ctx.tickCount() < deadline) {
        if (steps.step(null, false) != .proceed) return false;
        ctx.waitTicks(1);
        if (tryAcquireStream(state)) return true;
    }
    return false;
}

fn releaseStream(state: *State) void {
    @atomicStore(bool, &state.stream_lock, false, .release);
    if (@atomicLoad(bool, &state.refill_waiting, .acquire)) {
        _ = @atomicRmw(u64, &state.refill_release_wakes, .Add, 1, .monotonic);
        scheduleRefillWork(state);
    }
    if (@atomicLoad(bool, &state.control_wait_stream, .acquire)) scheduleControlWork(state);
}

fn dmaSlice(state: *State, index: usize) ?[]u8 {
    if (index >= DMA_BUFFER_COUNT) return null;
    const buffer = state.stream_dma;
    if (buffer.virt_addr == 0 or buffer.bytes == 0) return null;
    const available: usize = @intCast(buffer.bytes);
    const offset = index * DMA_BUFFER_BYTES;
    if (offset > available or DMA_BUFFER_BYTES > available - offset) return null;
    const ptr: [*]u8 = @ptrFromInt(buffer.virt_addr + offset);
    return ptr[0..DMA_BUFFER_BYTES];
}

fn setLastResult(state: *State, result: i32) i32 {
    state.last_result = result;
    if (result < 0 and result != r4os.abi.service_api_result_busy) _ = @atomicRmw(u64, &state.error_count, .Add, 1, .monotonic);
    return result;
}

fn noteHdaWarn(state: *State, ctx: *const r4os.r4dev.DriverContext2, message: [*:0]const u8) void {
    state.last_error = message;
    ctx.logWarn(message);
}

fn getParameter(state: *State, codec: u8, node: u8, parameter: u8) ?u32 {
    return sendVerb(state, makeVerb(codec, node, 0xF00, parameter));
}

fn getPinConfig(state: *State, codec: u8, node: u8) ?u32 {
    return sendVerb(state, makeVerb(codec, node, VERB_GET_CONFIG_DEFAULT, 0));
}

fn setConverterStreamChannel(state: *State, codec: u8, node: u8, stream_id: u8, channel_id: u8) bool {
    const payload: u8 = ((stream_id & 0x0F) << 4) | (channel_id & 0x0F);
    return sendVerb(state, makeVerb(codec, node, 0x706, payload)) != null;
}

fn setPinControl(state: *State, codec: u8, node: u8, control: u8) bool {
    return sendVerb(state, makeVerb(codec, node, 0x707, control)) != null;
}

fn sendVerb(state: *State, verb: u32) ?u32 {
    if (state.transport_mode == .corb_rirb) return sendCorbVerb(state, verb);
    if (state.transport_mode == .immediate) {
        var ctx = context(state);
        return sendImmediateVerb(state, &ctx, verb);
    }
    return null;
}

fn sendCorbVerb(state: *State, verb: u32) ?u32 {
    if (state.corb.virt_addr == 0 or state.rirb.virt_addr == 0 or
        state.corb_entries == 0 or state.rirb_entries == 0)
    {
        return null;
    }
    var ctx = context(state);
    const base = mmioBase(state);
    const codec: u8 = @truncate(verb >> 28);
    const deadline = ctx.tickCount() +| msTicks(&ctx, COMMAND_TIMEOUT_MS);
    var next_wp = command_ring.next(state.corb_write_pointer, state.corb_entries);
    while (command_ring.isFull(state.corb_write_pointer, read16(base + REG_CORBRP) & 0x00FF, state.corb_entries)) {
        if (ctx.tickCount() >= deadline) {
            _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
            return null;
        }
        if ((read8(base + REG_CORBSTS) & CORBSTS_MEMORY_ERROR) != 0) {
            _ = @atomicRmw(u64, &state.transport_error_count, .Add, 1, .monotonic);
            return null;
        }
        ctx.waitTicks(1);
        next_wp = command_ring.next(state.corb_write_pointer, state.corb_entries);
    }

    const corb: [*]volatile u32 = @ptrFromInt(state.corb.virt_addr);
    corb[@intCast(next_wp)] = verb;
    dmaBarrier();
    state.corb_write_pointer = next_wp;
    _ = @atomicRmw(u64, &state.command_count, .Add, 1, .monotonic);
    write16(base + REG_CORBWP, next_wp);

    // Give this solicited DMA response one bounded short polling burst before
    // sleeping. One tick per normally immediate reply can exhaust an entire
    // ELD read's unchanged 100-ms deadline. Missing replies still yield and
    // expire through that same command deadline and existing wait path.
    var response_burst = command_ring.ResponseBurst{};
    while (ctx.tickCount() <= deadline) {
        const corb_status = read8(base + REG_CORBSTS);
        const rirb_status = read8(base + REG_RIRBSTS);
        if ((corb_status & CORBSTS_MEMORY_ERROR) != 0 or (rirb_status & RIRBSTS_OVERRUN) != 0) {
            if ((corb_status & CORBSTS_MEMORY_ERROR) != 0) write8(base + REG_CORBSTS, CORBSTS_MEMORY_ERROR);
            if ((rirb_status & RIRBSTS_OVERRUN) != 0) write8(base + REG_RIRBSTS, RIRBSTS_OVERRUN);
            _ = @atomicRmw(u64, &state.transport_error_count, .Add, 1, .monotonic);
            return null;
        }

        const hardware_wp = command_ring.normalize(read16(base + REG_RIRBWP) & 0x00FF, state.rirb_entries);
        const rirb: [*]volatile RirbEntry = @ptrFromInt(state.rirb.virt_addr);
        while (state.rirb_read_pointer != hardware_wp and response_burst.canConsume()) {
            state.rirb_read_pointer = command_ring.next(state.rirb_read_pointer, state.rirb_entries);
            dmaBarrier();
            const raw = rirb[@intCast(state.rirb_read_pointer)];
            response_burst.consumed();
            const response = command_ring.decodeResponse(raw.response, raw.extended);
            if (response.unsolicited) {
                _ = @atomicRmw(u64, &state.unsolicited_response_count, .Add, 1, .monotonic);
                continue;
            }
            if (!command_ring.isMatchingSolicited(response, codec)) {
                _ = @atomicRmw(u64, &state.mismatched_response_count, .Add, 1, .monotonic);
                continue;
            }
            _ = @atomicRmw(u64, &state.response_count, .Add, 1, .monotonic);
            if ((rirb_status & RIRBSTS_RESPONSE) != 0) write8(base + REG_RIRBSTS, RIRBSTS_RESPONSE);
            return response.value;
        }
        if ((rirb_status & RIRBSTS_RESPONSE) != 0) write8(base + REG_RIRBSTS, RIRBSTS_RESPONSE);
        if (!response_burst.shouldWait()) {
            std.atomic.spinLoopHint();
            continue;
        }
        ctx.waitTicks(1);
        response_burst.waited();
    }
    _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
    return null;
}

fn sendImmediateVerb(state: *State, ctx: *const r4os.r4dev.DriverContext2, verb: u32) ?u32 {
    const base = mmioBase(state);
    if (!wait16ClearTimed(ctx, base + REG_ICIS, ICIS_BUSY, COMMAND_TIMEOUT_MS)) {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return null;
    }
    write16(base + REG_ICIS, ICIS_VALID);
    write32(base + REG_ICOI, verb);
    write16(base + REG_ICIS, ICIS_BUSY);
    if (!wait16ClearTimed(ctx, base + REG_ICIS, ICIS_BUSY, COMMAND_TIMEOUT_MS)) {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return null;
    }
    if ((read16(base + REG_ICIS) & ICIS_VALID) == 0) {
        _ = @atomicRmw(u64, &state.timeout_count, .Add, 1, .monotonic);
        return null;
    }

    const response = read32(base + REG_ICII);
    write16(base + REG_ICIS, ICIS_VALID);
    _ = @atomicRmw(u64, &state.command_count, .Add, 1, .monotonic);
    _ = @atomicRmw(u64, &state.response_count, .Add, 1, .monotonic);
    return response;
}

fn clearCodecInfo(state: *State) void {
    state.discovered_codec_count = 0;
    var i: usize = 0;
    while (i < MAX_CODECS) : (i += 1) state.codecs[i] = .{};
}

fn mmioBase(state: *State) u64 {
    return state.mmio.virt_addr;
}

fn makeVerb(codec: u8, node: u8, verb: u16, payload: u8) u32 {
    return (@as(u32, codec & 0x0F) << 28) |
        (@as(u32, node) << 20) |
        (@as(u32, verb & 0x0FFF) << 8) |
        @as(u32, payload);
}

fn makeLongVerb(codec: u8, node: u8, verb: u16, payload: u16) u32 {
    return (@as(u32, codec & 0x0F) << 28) |
        (@as(u32, node) << 20) |
        (@as(u32, verb & 0x000F) << 16) |
        @as(u32, payload);
}

fn firstCodecAddress(state: *State) ?u8 {
    var i: u8 = 0;
    while (i < 15) : (i += 1) {
        if ((state.codec_mask & (@as(u16, 1) << @intCast(i))) != 0) return i;
    }
    return null;
}

fn subNodeStart(value: u32) u8 {
    return @truncate((value >> 16) & 0xFF);
}

fn subNodeCount(value: u32) u8 {
    return @truncate(value & 0xFF);
}

fn nodeRangeValid(start: u8, count: u8) bool {
    return codec_inventory.decodeNodeRange((@as(u32, start) << 16) | count) != null;
}

fn pinDefaultDevice(config: u32) u8 {
    return @truncate((config >> PIN_DEFAULT_DEVICE_SHIFT) & PIN_DEFAULT_DEVICE_MASK);
}

fn pinIsConnected(config: u32) bool {
    const connectivity: u8 = @truncate((config >> PIN_DEFAULT_CONNECTIVITY_SHIFT) & PIN_DEFAULT_CONNECTIVITY_MASK);
    return connectivity != PIN_CONNECTIVITY_NONE;
}

fn isAnalogOutputDevice(device: u8) bool {
    return device == PIN_DEVICE_LINE_OUT or device == PIN_DEVICE_SPEAKER or device == PIN_DEVICE_HEADPHONE;
}

fn isDigitalOutputDevice(device: u8) bool {
    return device == PIN_DEVICE_SPDIF_OUT or device == PIN_DEVICE_DIGITAL_OTHER_OUT;
}

fn countBits16(value: u16) u8 {
    var v = value;
    var count: u8 = 0;
    while (v != 0) : (v >>= 1) {
        if ((v & 1) != 0) count += 1;
    }
    return count;
}

fn optionEnabled(ctx: *const r4os.r4dev.DriverContext2, key: [*:0]const u8) bool {
    const value = ctx.getOption("HDA", key);
    return zEq(value, "1") or zEq(value, "yes") or zEq(value, "true") or zEq(value, "on");
}

fn optionDisabled(ctx: *const r4os.r4dev.DriverContext2, key: [*:0]const u8) bool {
    const value = ctx.getOption("HDA", key);
    return zEq(value, "0") or zEq(value, "no") or zEq(value, "false") or zEq(value, "off") or zEq(value, "disabled");
}

fn zEq(z: [*:0]const u8, text: []const u8) bool {
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (upper(z[i]) != upper(text[i])) return false;
    }
    return z[i] == 0;
}

fn failStage(state: *State, stage: InitStage) void {
    state.stage = .failed;
    state.failed_stage = stage;
}

fn initFailureCode(stage: InitStage) i32 {
    return switch (stage) {
        .pci => -11,
        .mmio => -12,
        .reset => -13,
        .transport => -14,
        .discovery => -15,
        .route => -16,
        .stream_dma, .position_dma => -17,
        .irq => -18,
        .backend => -19,
        else => -19,
    };
}

fn context(state: *State) r4os.r4dev.DriverContext2 {
    return r4os.r4dev.DriverContext2.init(state.api);
}

fn read8(addr: u64) u8 {
    const ptr: *volatile u8 = @ptrFromInt(addr);
    return ptr.*;
}

fn read16(addr: u64) u16 {
    const ptr: *volatile u16 = @ptrFromInt(addr);
    return ptr.*;
}

fn read32(addr: u64) u32 {
    const ptr: *volatile u32 = @ptrFromInt(addr);
    return ptr.*;
}

fn write8(addr: u64, value: u8) void {
    const ptr: *volatile u8 = @ptrFromInt(addr);
    ptr.* = value;
}

fn write16(addr: u64, value: u16) void {
    const ptr: *volatile u16 = @ptrFromInt(addr);
    ptr.* = value;
}

fn write32(addr: u64, value: u32) void {
    const ptr: *volatile u32 = @ptrFromInt(addr);
    ptr.* = value;
}

fn dmaBarrier() void {
    asm volatile ("mfence" ::: .{ .memory = true });
}

fn wait8ClearTimed(ctx: *const r4os.r4dev.DriverContext2, addr: u64, mask: u8, timeout_ms: u64) bool {
    const start = ctx.tickCount();
    const span = msTicks(ctx, timeout_ms);
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(span +| 8, .task);
    while ((read8(addr) & mask) != 0) {
        if (steps.step(null, false) != .proceed or controller_reset.expired(start, ctx.tickCount(), span)) return false;
        ctx.waitTicks(1);
    }
    return true;
}

fn wait8SetTimed(ctx: *const r4os.r4dev.DriverContext2, addr: u64, mask: u8, timeout_ms: u64) bool {
    const start = ctx.tickCount();
    const span = msTicks(ctx, timeout_ms);
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(span +| 8, .task);
    while ((read8(addr) & mask) == 0) {
        if (steps.step(null, false) != .proceed or controller_reset.expired(start, ctx.tickCount(), span)) return false;
        ctx.waitTicks(1);
    }
    return true;
}

fn wait16ClearTimed(ctx: *const r4os.r4dev.DriverContext2, addr: u64, mask: u16, timeout_ms: u64) bool {
    return wait16ValueTimed(ctx, addr, mask, 0, timeout_ms);
}

fn wait16ValueTimed(ctx: *const r4os.r4dev.DriverContext2, addr: u64, mask: u16, value: u16, timeout_ms: u64) bool {
    const start = ctx.tickCount();
    const span = msTicks(ctx, timeout_ms);
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(span +| 8, .task);
    while ((read16(addr) & mask) != value) {
        if (steps.step(null, false) != .proceed or controller_reset.expired(start, ctx.tickCount(), span)) return false;
        ctx.waitTicks(1);
    }
    return true;
}

fn wait32SetTimed(ctx: *const r4os.r4dev.DriverContext2, addr: u64, mask: u32, timeout_ms: u64) bool {
    const start = ctx.tickCount();
    const span = msTicks(ctx, timeout_ms);
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(span +| 8, .task);
    while ((read32(addr) & mask) == 0) {
        if (steps.step(null, false) != .proceed or controller_reset.expired(start, ctx.tickCount(), span)) return false;
        ctx.waitTicks(1);
    }
    return true;
}

fn wait32ClearTimed(ctx: *const r4os.r4dev.DriverContext2, addr: u64, mask: u32, timeout_ms: u64) bool {
    const start = ctx.tickCount();
    const span = msTicks(ctx, timeout_ms);
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(span +| 8, .task);
    while ((read32(addr) & mask) != 0) {
        if (steps.step(null, false) != .proceed or controller_reset.expired(start, ctx.tickCount(), span)) return false;
        ctx.waitTicks(1);
    }
    return true;
}

fn wait32Set(addr: u64, mask: u32, limit: u32) bool {
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(limit, .no_sleep);
    while ((read32(addr) & mask) == 0) {
        if (steps.step(null, false) != .proceed) break;
    }
    return (read32(addr) & mask) != 0;
}

fn wait32Clear(addr: u64, mask: u32, limit: u32) bool {
    var steps = r4os.driver_poll_budget.DriverPollBudget.initIterations(limit, .no_sleep);
    while ((read32(addr) & mask) != 0) {
        if (steps.step(null, false) != .proceed) break;
    }
    return (read32(addr) & mask) == 0;
}

fn logDevice(ctx: *const r4os.r4dev.DriverContext2, info: r4os.abi.PciDeviceInfo) void {
    var line: [128:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D device ");
    appendDec(&line, &len, info.bus);
    appendText(&line, &len, ":");
    appendDec(&line, &len, info.device);
    appendText(&line, &len, ".");
    appendDec(&line, &len, info.function);
    appendText(&line, &len, " vendor=0x");
    appendHex(&line, &len, info.vendor_id, 4);
    appendText(&line, &len, " device=0x");
    appendHex(&line, &len, info.device_id, 4);
    appendText(&line, &len, " irq=");
    appendDec(&line, &len, info.interrupt_line);
    logLine(ctx, &line, len);
}

fn logMmio(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    var line: [160:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D mmio phys=0x");
    appendHex(&line, &len, state.mmio.phys_addr, 16);
    appendText(&line, &len, " virt=0x");
    appendHex(&line, &len, state.mmio.virt_addr, 16);
    appendText(&line, &len, " gcap=0x");
    appendHex(&line, &len, state.gcap, 4);
    appendText(&line, &len, " ver=");
    appendDec(&line, &len, state.version_major);
    appendText(&line, &len, ".");
    appendDec(&line, &len, state.version_minor);
    appendText(&line, &len, " streams=");
    appendDec(&line, &len, state.output_stream_count);
    appendText(&line, &len, "/");
    appendDec(&line, &len, state.input_stream_count);
    appendText(&line, &len, "/");
    appendDec(&line, &len, state.bidi_stream_count);
    appendText(&line, &len, " codec-mask=0x");
    appendHex(&line, &len, state.codec_mask, 4);
    logLine(ctx, &line, len);
}

fn logTransport(state: *State, ctx: *const r4os.r4dev.DriverContext2, codec: u8, vendor_id: u32) void {
    var line: [128:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D transport ");
    appendText(&line, &len, if (state.transport_mode == .corb_rirb) "corb-rirb" else if (state.transport_mode == .immediate) "immediate-fallback" else "none");
    appendText(&line, &len, " codec=");
    appendDec(&line, &len, codec);
    appendText(&line, &len, " vendor=0x");
    appendHex(&line, &len, vendor_id, 8);
    logLine(ctx, &line, len);
}

fn logControllerCandidate(
    ctx: anytype,
    candidate: ControllerCandidateSnapshot,
) void {
    var line: [if (@TypeOf(ctx.*) == r4os.r4dev.DriverContext2) 256 else close_diagnostics.max_body_bytes:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D controller candidate index=");
    appendDec(&line, &len, candidate.evidence.inventory_index);
    appendText(&line, &len, " pci=");
    appendDec(&line, &len, candidate.bus);
    appendText(&line, &len, ":");
    appendDec(&line, &len, candidate.device);
    appendText(&line, &len, ".");
    appendDec(&line, &len, candidate.function);
    appendText(&line, &len, " vendor=0x");
    appendHex(&line, &len, candidate.vendor_id, 4);
    appendText(&line, &len, " device=0x");
    appendHex(&line, &len, candidate.device_id, 4);
    appendText(&line, &len, " irq=");
    appendDec(&line, &len, candidate.interrupt_line);
    appendText(&line, &len, " transport=");
    appendText(&line, &len, if (candidate.evidence.transport_ready) "yes" else "no");
    appendText(&line, &len, " complete=");
    appendText(&line, &len, if (candidate.evidence.discovery_complete) "yes" else "no");
    appendText(&line, &len, " codecs=");
    appendDec(&line, &len, candidate.evidence.codec_count);
    appendText(&line, &len, " analog=");
    appendDec(&line, &len, candidate.evidence.analog_output_pins);
    appendText(&line, &len, " digital=");
    appendDec(&line, &len, candidate.evidence.digital_output_pins);
    appendText(&line, &len, " route=");
    appendText(&line, &len, if (candidate.evidence.route_ready) "yes" else "no");
    logLine(ctx, &line, len);
}

fn captureControllerEvidence(state: *State) void {
    // Since independent-controller registration, this backend's probe has
    // exactly one PCI candidate. Preserve its actual immutable discovery
    // evidence, rather than the empty former winner-selection array.
    var evidence = controller_policy.Evidence{
        .inventory_index = state.selected_inventory_index,
        .transport_ready = state.transport_ready,
        .discovery_complete = state.codec_ready,
        .codec_count = state.discovered_codec_count,
        .route_ready = state.output_path_ok,
    };
    for (state.output_catalog[0..state.output_count], 0..) |candidate, index| {
        if (candidate.role == .hdmi) {
            evidence.digital_output_pins += 1;
            if (candidate.sink.availability == .ready) evidence.connected_hdmi = true;
        } else evidence.analog_output_pins += 1;
        var unique = true;
        for (state.output_catalog[0..index]) |previous| {
            if (previous.codec == candidate.codec and previous.converter == candidate.converter) {
                unique = false;
                break;
            }
        }
        if (unique) evidence.output_converters += 1;
    }
    state.controller_candidates[0] = .{
        .present = true,
        .bus = state.info.bus,
        .device = state.info.device,
        .function = state.info.function,
        .vendor_id = state.info.vendor_id,
        .device_id = state.info.device_id,
        .interrupt_line = state.info.interrupt_line,
        .evidence = evidence,
    };
    state.controller_candidate_count = 1;
    state.controller_rejected_count = 0;
}

fn logControllerSelectionEvidence(state: anytype, ctx: anytype) void {
    var index: usize = 0;
    while (index < state.controller_candidate_count) : (index += 1) {
        const candidate = state.controller_candidates[index];
        if (candidate.present) logControllerCandidate(ctx, candidate);
    }
    logSelectedController(state, ctx);
}

fn logSelectedController(state: anytype, ctx: anytype) void {
    var line: [if (@TypeOf(ctx.*) == r4os.r4dev.DriverContext2) 128 else close_diagnostics.max_body_bytes:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D selected controller index=");
    appendDec(&line, &len, state.selected_inventory_index);
    appendText(&line, &len, " candidates=");
    appendDec(&line, &len, state.controller_candidate_count);
    appendText(&line, &len, " rejected=");
    appendDec(&line, &len, state.controller_rejected_count);
    logLine(ctx, &line, len);
}

fn logCodecInfo(ctx: *const r4os.r4dev.DriverContext2, info: *const CodecInfo) void {
    var line: [144:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D codec ");
    appendDec(&line, &len, info.address);
    appendText(&line, &len, " vendor=0x");
    appendHex(&line, &len, info.vendor_id, 8);
    appendText(&line, &len, " rev=0x");
    appendHex(&line, &len, info.revision_id, 8);
    appendText(&line, &len, " afg=");
    appendDec(&line, &len, info.afg_node);
    appendText(&line, &len, " widgets=");
    appendDec(&line, &len, info.discovered_widgets);
    appendText(&line, &len, " out=");
    appendDec(&line, &len, info.output_count);
    appendText(&line, &len, " pin=");
    appendDec(&line, &len, info.pin_count);
    logLine(ctx, &line, len);
}

fn logOutputCandidate(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    var line: [192:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D output candidate codec=");
    appendDec(&line, &len, state.output.codec);
    appendText(&line, &len, " afg=");
    appendDec(&line, &len, state.output.afg);
    appendText(&line, &len, " conv=");
    appendDec(&line, &len, state.output.converter);
    appendText(&line, &len, " pin=");
    appendDec(&line, &len, state.output.pin);
    appendText(&line, &len, " role=");
    appendText(&line, &len, outputRoleName(state.output.role));
    appendText(&line, &len, " assoc=");
    appendDec(&line, &len, codec_program.association(state.output.pin_config));
    appendText(&line, &len, " seq=");
    appendDec(&line, &len, codec_program.sequence(state.output.pin_config));
    appendText(&line, &len, " depth=");
    appendDec(&line, &len, state.output.route.count);
    logLine(ctx, &line, len);
}

fn logOutputPath(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    var line: [224:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D output path codec=");
    appendDec(&line, &len, state.output.codec);
    appendText(&line, &len, " afg=");
    appendDec(&line, &len, state.output.afg);
    appendText(&line, &len, " conv=");
    appendDec(&line, &len, state.output.converter);
    appendText(&line, &len, " pin=");
    appendDec(&line, &len, state.output.pin);
    appendText(&line, &len, " stream=");
    appendDec(&line, &len, state.output_stream_id);
    appendText(&line, &len, " format=0x");
    appendHex(&line, &len, HDA_FORMAT_48K_STEREO_S16, 4);
    appendText(&line, &len, " verbs=");
    appendDec(&line, &len, state.output_program_operations);
    appendText(&line, &len, " eapd=");
    appendText(&line, &len, if (state.output_eapd_set) "yes" else "no");
    logLine(ctx, &line, len);
    logOutputRoute(state, ctx);
    logOutputVerbPlan(state, ctx);
}

fn logOutputRoute(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    var line: [320:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D route ");
    var index: usize = 0;
    while (index < state.output.route.count) : (index += 1) {
        if (index != 0) appendText(&line, &len, ">");
        appendDec(&line, &len, state.output.route.nodes[index]);
        if (index + 1 < state.output.route.count) {
            appendText(&line, &len, "[");
            appendDec(&line, &len, state.output.route.connection_indices[index]);
            appendText(&line, &len, "]");
        }
    }
    logLine(ctx, &line, len);
}

fn logOutputVerbPlan(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    const operations = state.route_program_plan.slice();
    var start: usize = 0;
    while (start < operations.len) {
        var line: [256:0]u8 = undefined;
        var len: usize = 0;
        appendText(&line, &len, "HDA.R4D verb plan ");
        appendDec(&line, &len, start);
        appendText(&line, &len, ":");
        const end = @min(start + 8, operations.len);
        var index = start;
        while (index < end) : (index += 1) {
            const operation = operations[index];
            appendText(&line, &len, " ");
            appendText(&line, &len, operationName(operation.kind));
            appendText(&line, &len, "@");
            appendDec(&line, &len, operation.node);
            appendText(&line, &len, "=0x");
            appendHex(&line, &len, operation.value, 4);
        }
        logLine(ctx, &line, len);
        start = end;
    }
}

fn logJackPolicy(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    var line: [176:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D jack sense=");
    appendText(&line, &len, switch (state.jack_sense) {
        .unavailable => "unavailable-fixed-fallback",
        .absent => "absent",
        .present => "present",
    });
    appendText(&line, &len, " active=");
    appendText(&line, &len, outputRoleName(state.output.role));
    appendText(&line, &len, " polling=");
    appendText(&line, &len, if (state.jack_poll_supported) "status-250ms" else "off");
    appendText(&line, &len, " switches=");
    appendDec(&line, &len, state.jack_switch_count);
    logLine(ctx, &line, len);
}

fn outputRoleName(role: codec_program.PinRole) []const u8 {
    return switch (role) {
        .line_out => "line-out",
        .speaker => "speaker",
        .headphone => "headphone",
        .hdmi => "hdmi",
    };
}

fn operationName(kind: codec_program.OperationKind) []const u8 {
    return switch (kind) {
        .set_power_d0 => "pwr",
        .verify_power_d0 => "pwr?",
        .clear_stream => "stream0",
        .verify_stream => "stream?",
        .set_format => "fmt",
        .verify_format => "fmt?",
        .set_connection => "select",
        .set_amp => "amp",
        .set_pin_control => "pin",
        .set_eapd => "eapd",
        .set_stream => "stream",
        .set_digital => "digital",
        .set_channel_count => "channels",
        .set_amd_allocation => "set_amd_allocation",
        .set_amd_downmix => "set_amd_downmix",
        .set_amd_remap => "set_amd_remap",
        .set_amd_ramp => "set_amd_ramp",
        .set_amd_slot => "set_amd_slot",
        .clear_amd_hbr => "clear_amd_hbr",
        .set_hdmi_slot => "slot",
        .set_dip_index => "dip-index",
        .set_dip_byte => "dip-byte",
        .set_dip_xmit => "dip-xmit",
    };
}

fn logStreamDma(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    var line: [224:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D stream dma desc=");
    appendDec(&line, &len, state.stream_desc_index);
    appendText(&line, &len, " bdl=0x");
    appendHex(&line, &len, state.stream_bdl.phys_addr, 16);
    appendText(&line, &len, " buffers=");
    appendDec(&line, &len, DMA_BUFFER_COUNT);
    appendText(&line, &len, " bytes=");
    appendDec(&line, &len, DMA_BUFFER_BYTES);
    appendText(&line, &len, " format=0x");
    appendHex(&line, &len, state.stream_format, 4);
    appendText(&line, &len, " kind=");
    appendText(&line, &len, if (state.stream_desc_bidirectional) "bidi-output" else "output");
    appendText(&line, &len, " total=");
    appendDec(&line, &len, state.stream_desc_total);
    appendText(&line, &len, " position=");
    appendText(&line, &len, if (state.position_dma_enabled) "dma+lpib" else "lpib-fallback");
    logLine(ctx, &line, len);
}

fn logInterruptSetup(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    var line: [128:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D interrupts mode=");
    appendText(&line, &len, if (state.irq_mode == 2) "msi" else if (state.irq_mode == 1) "intx" else "none");
    appendText(&line, &len, " routes=");
    appendDec(&line, &len, state.irq_route_count);
    appendText(&line, &len, " first=");
    appendDec(&line, &len, state.irq_routes[0]);
    appendText(&line, &len, " exact=");
    appendText(&line, &len, if (state.irq_mode == 2 or state.intx_route_exact) "yes" else "no");
    logLine(ctx, &line, len);
}

fn logIdleSummary(state: anytype, ctx: anytype) void {
    var line: [if (@TypeOf(ctx.*) == r4os.r4dev.DriverContext2) 256 else close_diagnostics.max_body_bytes:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.IDLE pci=");
    appendHex(&line, &len, state.info.bus, 2);
    appendText(&line, &len, ":");
    appendHex(&line, &len, state.info.device, 2);
    appendText(&line, &len, ".");
    appendDec(&line, &len, state.info.function);
    appendText(&line, &len, " stops=");
    appendDec(&line, &len, state.idle_stop_count);
    appendText(&line, &len, " resumes=");
    appendDec(&line, &len, state.idle_resume_count);
    appendText(&line, &len, " tails=");
    appendDec(&line, &len, state.idle_tail_count);
    appendText(&line, &len, " irq=");
    appendDec(&line, &len, @atomicLoad(u64, &state.irq_count, .acquire));
    appendText(&line, &len, " work=");
    appendDec(&line, &len, @atomicLoad(u64, &state.irq_work_submitted, .acquire));
    appendText(&line, &len, " padded=");
    appendDec(&line, &len, state.tail_padding_frames);
    appendText(&line, &len, " dropped=");
    appendDec(&line, &len, state.dropped_frame_count);
    logLine(ctx, &line, len);
}

fn logPlaybackSummary(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    if (!@atomicLoad(bool, &state.initialized, .acquire) and state.start_count == 0 and state.write_count == 0) return;
    var line: [224:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D playback summary irq=");
    appendText(&line, &len, if (state.irq_mode == 2) "msi" else if (state.irq_mode == 1) "intx" else "none");
    appendText(&line, &len, " hits=");
    appendDec(&line, &len, @atomicLoad(u64, &state.irq_count, .acquire));
    appendText(&line, &len, " work=");
    appendDec(&line, &len, @atomicLoad(u64, &state.irq_work_submitted, .acquire));
    appendText(&line, &len, " writes=");
    appendDec(&line, &len, state.write_count);
    appendText(&line, &len, " periods=");
    appendDec(&line, &len, state.refill_count);
    appendText(&line, &len, " underruns=");
    appendDec(&line, &len, state.underrun_count);
    appendText(&line, &len, " errors=");
    appendDec(&line, &len, @atomicLoad(u64, &state.error_count, .acquire) + @atomicLoad(u64, &state.fifo_error_count, .acquire) + @atomicLoad(u64, &state.descriptor_error_count, .acquire) + state.position_recovery_count + state.queue_overflow_count + state.drain_timeout_count + state.refill_timeout_count);
    logLine(ctx, &line, len);

    var detail: [384:0]u8 = undefined;
    len = 0;
    appendText(&detail, &len, "HDA.R4D stream summary frames=");
    appendDec(&detail, &len, state.converted_frame_count);
    appendText(&detail, &len, " dropped=");
    appendDec(&detail, &len, state.dropped_frame_count);
    appendText(&detail, &len, " lpib=");
    appendDec(&detail, &len, state.stream_lpib_observed);
    appendText(&detail, &len, " pos=");
    appendText(&detail, &len, if (state.position_source == .dma) "dma" else "lpib");
    appendText(&detail, &len, " dmaPos=");
    appendDec(&detail, &len, state.position_dma_observed);
    appendText(&detail, &len, " posFallback=");
    appendDec(&detail, &len, state.position_fallback_count);
    appendText(&detail, &len, " posMismatch=");
    appendDec(&detail, &len, state.position_source_mismatch_count);
    appendText(&detail, &len, " posRecovery=");
    appendDec(&detail, &len, state.position_recovery_count);
    appendText(&detail, &len, " freeze/jump=");
    appendDec(&detail, &len, state.position_freeze_count);
    appendText(&detail, &len, "/");
    appendDec(&detail, &len, state.position_jump_count);
    appendText(&detail, &len, " bcis=");
    appendDec(&detail, &len, @atomicLoad(u64, &state.bcis_count, .acquire));
    appendText(&detail, &len, " fifoe=");
    appendDec(&detail, &len, @atomicLoad(u64, &state.fifo_error_count, .acquire));
    appendText(&detail, &len, " dese=");
    appendDec(&detail, &len, @atomicLoad(u64, &state.descriptor_error_count, .acquire));
    appendText(&detail, &len, " silence=");
    appendDec(&detail, &len, state.silence_refill_count);
    appendText(&detail, &len, " drainTimeouts=");
    appendDec(&detail, &len, state.drain_timeout_count);
    appendText(&detail, &len, " postroll=");
    appendDec(&detail, &len, state.drain_postroll_period_count);
    appendText(&detail, &len, " workDrops=");
    appendDec(&detail, &len, @atomicLoad(u64, &state.irq_work_dropped, .acquire));
    logLine(ctx, &detail, len);
}

fn logPlaybackReady(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    var line: [160:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.R4D playback backend ready codecs=");
    appendDec(&line, &len, state.discovered_codec_count);
    appendText(&line, &len, " transport=");
    appendText(&line, &len, if (state.transport_mode == .corb_rirb) "corb-rirb" else if (state.transport_mode == .immediate) "immediate-fallback" else "none");
    appendText(&line, &len, " reset=");
    appendText(&line, &len, if (state.reset_done) "done" else "missing");
    appendText(&line, &len, " commands=");
    appendDec(&line, &len, @atomicLoad(u64, &state.command_count, .acquire));
    appendText(&line, &len, " backend=");
    appendText(&line, &len, if (state.backend_registered) "registered" else "missing");
    logLine(ctx, &line, len);
}

/// Two bounded records form the complete diagnostic snapshot. Each remains
/// below the LogService record size and is emitted only for ready, close and
/// shutdown transitions, never for individual writes, verbs or interrupts.
fn logDiagnosticCore(state: anytype, ctx: anytype) void {
    var line: [if (@TypeOf(ctx.*) == r4os.r4dev.DriverContext2) 160 else close_diagnostics.max_body_bytes:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.DIAG core stage=");
    appendText(&line, &len, stageName(state.stage));
    appendText(&line, &len, " pci=");
    appendHex(&line, &len, state.info.bus, 2);
    appendText(&line, &len, ":");
    appendHex(&line, &len, state.info.device, 2);
    appendText(&line, &len, ".");
    appendDec(&line, &len, state.info.function);
    appendText(&line, &len, " id=");
    appendHex(&line, &len, state.info.vendor_id, 4);
    appendText(&line, &len, ":");
    appendHex(&line, &len, state.info.device_id, 4);
    appendText(&line, &len, " gcap=");
    appendHex(&line, &len, state.gcap, 4);
    appendText(&line, &len, " str=");
    appendDec(&line, &len, state.output_stream_count);
    appendText(&line, &len, "/");
    appendDec(&line, &len, state.input_stream_count);
    appendText(&line, &len, "/");
    appendDec(&line, &len, state.bidi_stream_count);
    appendText(&line, &len, " tr=");
    appendText(&line, &len, transportName(state));
    appendText(&line, &len, " codec=");
    appendDec(&line, &len, state.output.codec);
    appendText(&line, &len, "/");
    if (state.output.codec < state.codecs.len) {
        appendHex(&line, &len, state.codecs[state.output.codec].vendor_id, 8);
    } else {
        appendText(&line, &len, "00000000");
    }
    appendText(&line, &len, " afg=");
    appendDec(&line, &len, state.output.afg);
    appendText(&line, &len, " route=");
    appendDec(&line, &len, state.output.pin);
    appendText(&line, &len, ">");
    appendDec(&line, &len, state.output.converter);
    appendText(&line, &len, " pin=");
    appendText(&line, &len, outputRoleName(state.output.role));
    appendText(&line, &len, " fmt=");
    appendHex(&line, &len, state.stream_format, 4);
    logLine(ctx, &line, len);
}

fn logDiagnosticRuntime(state: anytype, ctx: anytype, phase: []const u8) void {
    var line: [if (@TypeOf(ctx.*) == r4os.r4dev.DriverContext2) 160 else close_diagnostics.max_body_bytes:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.DIAG run phase=");
    appendText(&line, &len, phase);
    appendText(&line, &len, " irq=");
    appendText(&line, &len, if (state.irq_mode == 2) "msi" else if (state.irq_mode == 1) "intx" else "none");
    appendText(&line, &len, " pos=");
    appendText(&line, &len, stream_hardware.diagnosticPositionMode(
        state.position_dma_enabled,
        state.position_dma_degraded,
        state.position_source,
    ));
    appendText(&line, &len, " pmis=");
    appendDec(&line, &len, state.position_source_mismatch_count);
    appendText(&line, &len, " pfb=");
    appendDec(&line, &len, state.position_fallback_count);
    appendText(&line, &len, " wr=");
    appendDec(&line, &len, state.write_count);
    appendText(&line, &len, " und=");
    appendDec(&line, &len, state.underrun_count);
    appendText(&line, &len, " fifo=");
    appendDec(&line, &len, @atomicLoad(u64, &state.fifo_error_count, .acquire));
    appendText(&line, &len, " dese=");
    appendDec(&line, &len, @atomicLoad(u64, &state.descriptor_error_count, .acquire));
    appendText(&line, &len, " prec=");
    appendDec(&line, &len, state.position_recovery_count);
    appendText(&line, &len, " rec=");
    appendDec(&line, &len, state.stream_recovery_count);
    appendText(&line, &len, " to=");
    appendDec(&line, &len, @atomicLoad(u64, &state.timeout_count, .acquire));
    appendText(&line, &len, " drain=");
    appendDec(&line, &len, state.drain_timeout_count);
    appendText(&line, &len, " wdrop=");
    appendDec(&line, &len, @atomicLoad(u64, &state.irq_work_dropped, .acquire));
    appendText(&line, &len, " own=");
    appendHex(&line, &len, state.lifecycle.snapshot(), 4);
    logLine(ctx, &line, len);
}

fn logInitFailure(state: *State, ctx: *const r4os.r4dev.DriverContext2, stage: InitStage) void {
    var line: [96:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.DIAG init-failed stage=");
    appendText(&line, &len, stageName(stage));
    appendText(&line, &len, " own=");
    appendHex(&line, &len, state.lifecycle.snapshot(), 4);
    logLine(ctx, &line, len);
}

fn logWriteRejectOnce(state: *State, ctx: *const r4os.r4dev.DriverContext2) void {
    if (state.write_reject_logged) return;
    state.write_reject_logged = true;
    var line: [128:0]u8 = undefined;
    var len: usize = 0;
    appendText(&line, &len, "HDA.DIAG write-reject present=");
    appendDec(&line, &len, @intFromBool(@atomicLoad(bool, &state.present, .acquire)));
    appendText(&line, &len, " dma=");
    appendDec(&line, &len, @intFromBool(state.dma_ready));
    appendText(&line, &len, " shutdown=");
    appendDec(&line, &len, @intFromBool(@atomicLoad(bool, &state.shutting_down, .acquire)));
    appendText(&line, &len, " stage=");
    appendText(&line, &len, stageName(state.stage));
    logLine(ctx, &line, len);
}

fn transportName(state: anytype) []const u8 {
    return switch (state.transport_mode) {
        .corb_rirb => "corb-rirb",
        .immediate => "immediate",
        .none => "none",
    };
}

fn stageName(stage: InitStage) []const u8 {
    return switch (stage) {
        .none => "none",
        .pci => "pci",
        .mmio => "mmio",
        .reset => "reset",
        .transport => "transport",
        .discovery => "discovery",
        .route => "route",
        .stream_dma => "stream-dma",
        .position_dma => "position-dma",
        .irq => "irq",
        .backend => "backend",
        .work => "work",
        .ready => "ready",
        .teardown => "teardown",
        .failed => "failed",
    };
}

fn logLine(ctx: anytype, line: anytype, len: usize) void {
    if (comptime @hasField(@TypeOf(ctx.*), "failed")) {
        if (len + 1 >= line.len) ctx.failed = true;
    }
    var capped = len;
    if (capped >= line.len) capped = line.len - 1;
    line[capped] = 0;
    const text: [*:0]u8 = @ptrCast(line);
    ctx.logInfo(text);
}

fn appendText(buf: anytype, len: *usize, text: []const u8) void {
    var i: usize = 0;
    while (i < text.len and len.* + 1 < buf.len) : (i += 1) {
        buf[len.*] = text[i];
        len.* += 1;
    }
}

fn appendDec(buf: anytype, len: *usize, value: anytype) void {
    var n: u64 = @intCast(value);
    var tmp: [20]u8 = undefined;
    var count: usize = 0;
    if (n == 0) {
        appendText(buf, len, "0");
        return;
    }
    while (n > 0 and count < tmp.len) : (count += 1) {
        tmp[count] = '0' + @as(u8, @intCast(n % 10));
        n /= 10;
    }
    while (count > 0) {
        count -= 1;
        if (len.* + 1 >= buf.len) return;
        buf[len.*] = tmp[count];
        len.* += 1;
    }
}

fn appendHex(buf: anytype, len: *usize, value: anytype, digits: usize) void {
    const hex = "0123456789ABCDEF";
    const raw: u64 = @intCast(value);
    var shift: usize = digits * 4;
    while (shift > 0) {
        shift -= 4;
        const nibble: usize = @intCast((raw >> @intCast(shift)) & 0xF);
        if (len.* + 1 >= buf.len) return;
        buf[len.*] = hex[nibble];
        len.* += 1;
    }
}

fn upper(c: u8) u8 {
    if (c >= 'a' and c <= 'z') return c - ('a' - 'A');
    return c;
}

const SnapshotTextProbe = struct {
    var bodies: [close_diagnostics.max_lines][close_diagnostics.max_body_bytes]u8 = undefined;
    var lengths: [close_diagnostics.max_lines]usize = undefined;
    var count: usize = 0;
    pub fn logInfo(_: *const @This(), text: [*:0]const u8) void {
        const value = std.mem.span(text);
        std.debug.assert(count < bodies.len and value.len < bodies[0].len);
        @memcpy(bodies[count][0..value.len], value);
        lengths[count] = value.len;
        count += 1;
    }
    fn find(prefix: []const u8) ?[]const u8 {
        for (0..count) |index| {
            const body = bodies[index][0..lengths[index]];
            if (std.mem.startsWith(u8, body, prefix)) return body;
        }
        return null;
    }
};

test "close snapshot owns copied values and every full width counter after live state changes" {
    const state = try std.testing.allocator.create(State);
    defer std.testing.allocator.destroy(state);
    state.* = .{};
    inline for (CloseSnapshot.numeric_fields) |field| @field(state, field) = std.math.maxInt(@FieldType(State, field));
    inline for (CloseSnapshot.atomic_fields) |field| @atomicStore(u64, &@field(state, field), std.math.maxInt(u64), .release);
    state.stage = .ready;
    state.controller_candidate_count = 1;
    state.controller_candidates[0].present = true;
    state.info.bus = 0x12;
    state.info.device = 0x1b;
    state.info.function = 3;
    state.output.codec = 3;
    state.output.afg = 1;
    state.output.pin = 7;
    state.output.converter = 2;
    state.codecs[3].vendor_id = 0x12345678;
    state.irq_mode = 2;
    const snapshot = CloseSnapshot.capture(state, 0x123456);
    inline for (CloseSnapshot.numeric_fields) |field| try std.testing.expectEqual(@as(u64, @field(state, field)), @field(snapshot, field));
    inline for (CloseSnapshot.atomic_fields) |field| try std.testing.expectEqual(std.math.maxInt(u64), @field(snapshot, field));
    try std.testing.expect(@sizeOf(CloseSnapshot) <= 2048 and @sizeOf(CloseSnapshot) < @sizeOf(State) / 16);
    state.* = .{};
    state.stream_desc_base = 1; // Any accidental live MMIO read would fault.
    SnapshotTextProbe.count = 0;
    const ctx = SnapshotTextProbe{};
    logControlSummary(&snapshot, &ctx);
    logControllerSelectionEvidence(&snapshot, &ctx);
    logDiagnosticCore(&snapshot, &ctx);
    logDiagnosticRuntime(&snapshot, &ctx, "close");
    logIdleSummary(&snapshot, &ctx);
    logCarrierSummary(&snapshot, &ctx);
    const core = SnapshotTextProbe.find("HDA.DIAG core").?;
    try std.testing.expect(std.mem.indexOf(u8, core, "codec=3/12345678") != null);
    try std.testing.expect(std.mem.indexOf(u8, core, "route=7>2") != null);
    const runtime = SnapshotTextProbe.find("HDA.DIAG run phase=close").?;
    try std.testing.expect(std.mem.indexOf(u8, runtime, "wr=18446744073709551615") != null);
    try std.testing.expect(std.mem.indexOf(u8, runtime, "wdrop=18446744073709551615") != null);
    try std.testing.expect(std.mem.indexOf(u8, runtime, " own=") != null);
    try std.testing.expect(std.mem.indexOf(u8, SnapshotTextProbe.find("HDA.CARRIER").?, "ctl=123456") != null);
}

test "close snapshot rejects changed output reset and controller identities" {
    const state = try std.testing.allocator.create(State);
    defer std.testing.allocator.destroy(state);
    state.* = .{};
    const identity = detailIdentity(state);
    try std.testing.expect(sameDetailEpoch(state, identity));
    state.pcm_cursor.current.output += 1;
    try std.testing.expect(!sameDetailEpoch(state, identity));
    state.pcm_cursor.current.output = identity.output;
    state.pcm_cursor.current.reset += 1;
    try std.testing.expect(!sameDetailEpoch(state, identity));
    state.pcm_cursor.current.reset = identity.reset;
    state.info.function = 1;
    try std.testing.expect(!sameDetailEpoch(state, identity));
}

test "retired PCM detail timing does not read the clock for invalid writes" {
    const t = @import("std").testing;
    const Probe = struct {
        var reads: usize = 0;
        fn tick() callconv(.c) u64 {
            reads += 1;
            return 123;
        }
    };
    Probe.reads = 0;
    var api: r4os.abi.DriverApi2 = undefined;
    @memset(std.mem.asBytes(&api), 0);
    api.magic = r4os.technical2.abi.driver_magic;
    api.version = r4os.technical2.abi.driver_version;
    api.size = @sizeOf(r4os.abi.DriverApi2);
    api.tick_count = Probe.tick;
    const bytes = [_]u8{ 1, 2, 3, 4 };
    var local: State = .{ .api = &api };
    try t.expectEqual(r4os.abi.service_api_result_invalid, writePcmInner(&local, &bytes, bytes.len, 0, 2, pcm.FORMAT_S16LE, null));
    try t.expectEqual(@as(i32, r4os.abi.service_api_result_invalid), local.last_result);
    try t.expectEqual(@as(u64, 1), local.error_count);
    const empty = r4os.abi.AudioBackendStatus{};
    const unavailable = r4os.abi.audio_duration_ticks_unavailable;
    try t.expectEqual(unavailable, empty.last_write_ticks);
    try t.expectEqual(unavailable, empty.max_write_ticks);
    try t.expectEqual(unavailable, empty.total_write_ticks);
    try t.expectEqual(unavailable, empty.last_refill_ticks);
    try t.expectEqual(unavailable, empty.max_refill_ticks);
    try t.expectEqual(unavailable, empty.total_refill_ticks);
    try t.expectEqual(@as(usize, 0), Probe.reads);
}

test "retired PCM detail timing preserves real refill work without clock reads" {
    const t = @import("std").testing;
    const Probe = struct {
        var reads: usize = 0;
        fn tick() callconv(.c) u64 {
            reads += 1;
            return 123;
        }
    };
    Probe.reads = 0;
    var api: r4os.abi.DriverApi2 = undefined;
    @memset(std.mem.asBytes(&api), 0);
    api.magic = r4os.technical2.abi.driver_magic;
    api.version = r4os.technical2.abi.driver_version;
    api.size = @sizeOf(r4os.abi.DriverApi2);
    api.tick_count = Probe.tick;
    var dma: [DMA_RING_BYTES]u8 = @splat(0xAA);
    var input: [DMA_BUFFER_BYTES]u8 = undefined;
    for (&input, 0..) |*byte, i| byte.* = @truncate(i * 73 + 19);
    var local: State = .{
        .api = &api,
        .playback_started = true,
        .stream_dma = .{ .virt_addr = @intFromPtr(&dma), .bytes = dma.len },
        .periods = stream_ring.PeriodBook.init(DMA_BUFFER_COUNT),
    };
    local.periods.running = true;
    local.periods.producer = 1; // Current DMA slot0 must remain untouched.
    try t.expect(local.pcm_cursor.accept(playback_cursor.period_frames));
    try t.expect(local.pcm_queue.writeAll(&local.pcm_queue_storage, &input));
    const ctx = context(&local);
    fillDmaPeriods(&local, &ctx);
    try t.expectEqual(@as(usize, 0), local.pcm_queue.used);
    try t.expectEqual(@as(usize, 1), local.periods.queued);
    try t.expect(local.periods.ready[1] and !local.periods.ready[0]);
    try t.expectEqualSlices(u8, &input, dma[DMA_BUFFER_BYTES .. 2 * DMA_BUFFER_BYTES]);
    for (dma[0..DMA_BUFFER_BYTES]) |byte| try t.expectEqual(@as(u8, 0xAA), byte);
    try t.expectEqual(@as(u64, 1), local.refill_count);
    try t.expect(local.pcm_cursor.available);
    try t.expectEqual(@as(u64, 480), local.pcm_cursor.current.accepted);
    try t.expectEqual(@as(u64, 480), local.pcm_cursor.current.submitted);
    try t.expectEqual(@as(u64, 0), local.pcm_cursor.current.consumed);
    try t.expectEqual(@as(usize, 0), Probe.reads);
}

test "HDA poll budget terminates real timed register helpers with a frozen clock" {
    const t = std.testing;
    const P = struct {
        var waits: usize = 0;
        fn tick() callconv(.c) u64 {
            return 100;
        }
        fn frequency() callconv(.c) u32 {
            return 100;
        }
        fn wait(_: u64) callconv(.c) void {
            waits += 1;
        }
    };
    var api: r4os.abi.DriverApi2 = undefined;
    @memset(std.mem.asBytes(&api), 0);
    api.magic = r4os.technical2.abi.driver_magic;
    api.version = r4os.technical2.abi.driver_version;
    api.size = @sizeOf(r4os.abi.DriverApi2);
    api.tick_count = P.tick;
    api.timer_frequency = P.frequency;
    api.wait_ticks = P.wait;
    const ctx = r4os.r4dev.DriverContext2.init(&api);
    var value: u32 align(4) = 0;
    P.waits = 0;
    try t.expect(!wait8SetTimed(&ctx, @intFromPtr(&value), 1, 10));
    try t.expect(!wait16ValueTimed(&ctx, @intFromPtr(&value), 1, 1, 10));
    try t.expect(!wait32SetTimed(&ctx, @intFromPtr(&value), 1, 10));
    try t.expect(!wait32Set(@intFromPtr(&value), 1, 3));
    value = 1;
    try t.expect(!wait8ClearTimed(&ctx, @intFromPtr(&value), 1, 10));
    try t.expect(!wait32ClearTimed(&ctx, @intFromPtr(&value), 1, 10));
    try t.expect(!wait32Clear(@intFromPtr(&value), 1, 3));
    try t.expect(P.waits > 0 and P.waits <= 64);
    try t.expectEqual(@as(u32, 1), value); // timeout never changes hardware state
}
