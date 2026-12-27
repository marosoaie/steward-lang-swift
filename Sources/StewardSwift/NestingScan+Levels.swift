extension NestingScan {
    /// The counted shapes, of every kind, that brackets' closes take back
    /// in a file, in all: the scan's brackets aren't always the parser's,
    /// so a close can take back shapes still on its stack. Real files take
    /// back a few hundred at most; 512 levels and 2,048 more of the
    /// costliest shape alone, `<` in a type, take between a half and two
    /// thirds of the stack in a debug build.
    static let takeBackBudget = 2_048
}
