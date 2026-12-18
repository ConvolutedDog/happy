// The official 333-entry pairing table, with variation selectors and order preserved.
const table: string[] = (
  '😉 😍 😛 😭 😱 😡 😎 😴 😵 😈 😬 😇 😏 👮 👷 💂 👶 👨 👩 👴 👵 😻 😽 🙀 👺 🙈 🙉 🙊 💀 👽 💩 🔥 💥 💤 👂 👀 👃 👅 👄 ' +
  '👍 👎 👌 👊 ✌️ ✋️ 👐 👆 👇 👉 👈 🙏 👏 💪 🚶 🏃 💃 👫 👪 👬 👭 💅 🎩 👑 👒 👟 👞 👠 👕 👗 👖 👙 👜 👓 🎀 💄 💛 💙 💜 💚 💍 💎 ' +
  '🐶 🐺 🐱 🐭 🐹 🐰 🐸 🐯 🐨 🐻 🐷 🐮 🐗 🐴 🐑 🐘 🐼 🐧 🐥 🐔 🐍 🐢 🐛 🐝 🐜 🐞 🐌 🐙 🐚 🐟 🐬 🐋 🐐 🐊 🐫 ' +
  '🍀 🌹 🌻 🍁 🌾 🍄 🌵 🌴 🌳 🌞 🌚 🌙 🌎 🌋 ⚡️ ☔️ ❄️ ⛄️ 🌀 🌈 🌊 🎓 🎆 🎃 👻 🎅 🎄 🎁 🎈 🔮 🎥 📷 💿 💻 ☎️ 📡 📺 📻 🔉 🔔 ⏳ ⏰ ⌚️ 🔒 🔑 ' +
  '🔎 💡 🔦 🔌 🔋 🚿 🚽 🔧 🔨 🚪 🚬 💣 🔫 🔪 💊 💉 💰 💵 💳 ✉️ 📫 📦 📅 📁 ✂️ 📌 📎 ✒️ ✏️ 📐 📚 🔬 🔭 🎨 🎬 🎤 🎧 🎵 🎹 🎻 🎺 🎸 👾 🎮 🃏 🎲 🎯 ' +
  '🏈 🏀 ⚽️ ⚾️ 🎾 🎱 🏉 🎳 🏁 🏇 🏆 🏊 🏄 ☕️ 🍼 🍺 🍷 🍴 🍕 🍔 🍟 🍗 🍱 🍚 🍜 🍡 🍳 🍞 🍩 🍦 🎂 🍰 🍪 🍫 🍭 🍯 🍎 🍏 🍊 🍋 🍒 🍇 🍉 🍓 🍑 🍌 🍐 🍍 🍆 🍅 🌽 ' +
  '🏡 🏥 🏦 ⛪️ 🏰 ⛺️ 🏭 🗻 🗽 🎠 🎡 ⛲️ 🎢 🚢 🚤 ⚓️ 🚀 ✈️ 🚁 🚂 🚋 🚎 🚌 🚙 🚗 🚕 🚛 🚨 🚔 🚒 🚑 🚲 🚠 🚜 🚦 ⚠️ 🚧 ⛽️ 🎰 🗿 🎪 🎭 ' +
  '🇯🇵 🇰🇷 🇩🇪 🇨🇳 🇺🇸 🇫🇷 🇪🇸 🇮🇹 🇷🇺 🇬🇧 1️⃣ 2️⃣ 3️⃣ 4️⃣ 5️⃣ 6️⃣ 7️⃣ 8️⃣ 9️⃣ 0️⃣ 🔟 ❗️ ❓ ♥️ ♦️ 💯 🔗 🔱 🔴 🔵 🔶 🔷'
).split(' ');

export function agentPairingEmoji(indices: number[]): string[] {
  if (indices.length !== 4 || indices.some((index: number): boolean =>
    !Number.isInteger(index) || index < 0 || index >= table.length)) throw new Error('agent_pair_response_invalid');
  return indices.map((index: number): string => table[index]);
}
