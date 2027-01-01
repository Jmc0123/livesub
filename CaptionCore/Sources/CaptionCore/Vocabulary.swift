import Foundation

/// Words the recogniser should expect. Apple advises keeping such lists short, at most 100 phrases.
public enum Vocabulary {
    public static let limit = 100

    static let streaming = [
        "xQC", "Kai Cenat", "IShowSpeed", "Pokimane", "Asmongold", "HasanAbi", "Adin Ross", "Twitch", "Kick",
        "gifted subs", "sub goal", "emote", "mods", "raid", "chat", "W chat", "GG", "pog", "copium", "malding",
        "goated", "rizz", "sus", "lowkey", "no cap", "bussin", "glazing", "brain rot", "crash out", "skill issue",
        "speedrun", "gank", "nerf", "buff", "meta", "smurf", "clutch", "aimbot", "respawn", "matchmaking",
        "Valorant", "Radiant", "Immortal", "Jett", "Reyna", "Omen", "Sova", "Raze", "Viper", "Cypher", "Killjoy",
        "Vandal", "Operator", "spike plant", "League of Legends", "Baron Nashor", "Yasuo", "Minecraft", "Elden Ring",
        "Counter-Strike", "Overwatch", "Fortnite", "GTA",
    ]

    /// The user's own words go first, so they are never the ones cut off.
    public static func words(custom: String) -> [String] {
        let own = custom.split { ",，、;；\n".contains($0) }
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        return Array((own + streaming).filter { seen.insert($0.lowercased()).inserted }.prefix(limit))
    }
}
