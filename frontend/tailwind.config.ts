// Tailwind 扫描路径与主题配置：只为扫描到的类生成样式；颜色语义统一供页面与组件复用。
import type { Config } from "tailwindcss";

const config: Config = {
  content: ["./app/**/*.{ts,tsx}", "./components/**/*.{ts,tsx}", "./lib/**/*.{ts,tsx}"],
  theme: {
    extend: {
      colors: {
        ink: "#252034",
        panel: "#f5f3f7",
        line: "#dfd9e6",
        accent: "#634caf",
        warn: "#b45309"
      }
    }
  },
  plugins: []
};

export default config;
