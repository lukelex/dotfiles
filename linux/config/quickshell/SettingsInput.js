function validate(field, text, data, unit = 1) {
  const raw = text.trim();
  if (field.kind === "text")
    return !raw || raw.length > 200 || /[\x00-\x1f]/.test(raw)
      ? "Enter 1–200 characters on one line." : "";
  const decimal = ["input.sensitivity", "display.latitude", "display.longitude"].includes(field.key);
  const number = Number(raw);
  const value = number * unit;
  const [min, max] = field.values;
  if (!/^[+-]?(?:\d+\.?\d*|\.\d+)$/.test(raw) || (!decimal && !Number.isInteger(number))
      || value < min || value > max)
    return `Enter a ${decimal ? "number" : "whole number"} from ${min / unit} to ${max / unit}.`;
  if (field.key.startsWith("power.")) {
    const levels = ["low", "critical", "urgent", "final"].map(level =>
      field.key === `power.${level}Threshold` ? value : data.power[level + "Threshold"]);
    if (levels.some((level, i) => i > 0 && level >= levels[i - 1]))
      return "Levels must decrease from low to critical, urgent and final, including disabled levels.";
  }
  if ((field.key === "connectivity.weakThreshold" && value >= data.connectivity.recoveryThreshold)
      || (field.key === "connectivity.recoveryThreshold" && value <= data.connectivity.weakThreshold))
    return "The recovery threshold must be higher than the weak signal threshold.";
  return "";
}
