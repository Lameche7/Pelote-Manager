export type VideoSample = {
  id: string;
  timestamp: number;
  bytesSent?: number;
  framesEncoded?: number;
  framesPerSecond?: number;
  frameWidth?: number;
  frameHeight?: number;
};

export type CameraMetrics = {
  width: number | null;
  height: number | null;
  fps: number | null;
  mbps: number | null;
};

const valid = (value: number | undefined): value is number =>
  typeof value === "number" && Number.isFinite(value) && value >= 0;

export function measureVideo(
  sample: VideoSample,
  previous?: VideoSample,
): CameraMetrics {
  const elapsed =
    previous?.id === sample.id
      ? (sample.timestamp - previous.timestamp) / 1000
      : 0;
  const rate = (current?: number, old?: number) =>
    elapsed > 0 && valid(current) && valid(old) && current >= old
      ? (current - old) / elapsed
      : null;
  const bytes = rate(sample.bytesSent, previous?.bytesSent);
  return {
    width:
      valid(sample.frameWidth) && sample.frameWidth > 0
        ? sample.frameWidth
        : null,
    height:
      valid(sample.frameHeight) && sample.frameHeight > 0
        ? sample.frameHeight
        : null,
    fps: valid(sample.framesPerSecond)
      ? sample.framesPerSecond
      : rate(sample.framesEncoded, previous?.framesEncoded),
    mbps: bytes === null ? null : (bytes * 8) / 1_000_000,
  };
}
