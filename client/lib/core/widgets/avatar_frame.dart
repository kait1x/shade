/// Persisted frame identifiers; existing names must never change.
enum AvatarFrame {
  none,
  minimal,
  silver,
  graphite,
  mercuryFang,
  lockCircuit,
  spectralOrbit,
  razorRelay,
}

extension AvatarFrameChrome on AvatarFrame {
  bool get isChrome => switch (this) {
        AvatarFrame.mercuryFang ||
        AvatarFrame.lockCircuit ||
        AvatarFrame.spectralOrbit ||
        AvatarFrame.razorRelay =>
          true,
        _ => false,
      };
}
