"use client";

import { useState, useEffect } from "react";
import { Plus, Minus, Shield, PieChart, Power, Network, Lock, Zap } from "lucide-react";

import NetworkMap from "./components/network-map";
import PrivacyModes from "./components/privacy-modes";
import ConnectionStats from "./components/connection-stats";
import AdBlocker from "./components/ad-blocker";

export default function VpnDashboard() {
  const [killSwitchEnabled, setKillSwitchEnabled] = useState(false);
  const [activeTab, setActiveTab] = useState("modes"); // 'modes', 'adblocker', 'network'
  const [activeDnsMode, setActiveDnsMode] = useState("recursive");
  const [activePrivacyMode, setActivePrivacyMode] = useState<string | null>(null);

  // Fetch initial state for kill switch and DNS mode
  useEffect(() => {
    const fetchState = async () => {
      try {
        const [killRes, dnsRes] = await Promise.all([
          fetch("/api/network/killswitch/status"),
          fetch("/api/dns-mode")
        ]);

        if (killRes.ok) {
          const killData = await killRes.json();
          setKillSwitchEnabled(killData.status === "enabled");
        }

        if (dnsRes.ok) {
          const dnsData = await dnsRes.json();
          setActiveDnsMode(dnsData.active_mode);
        }
      } catch (e) {
        console.error("Failed to fetch dashboard state", e);
      }
    };
    fetchState();
  }, []);

  const toggleKillSwitch = async () => {
    const action = killSwitchEnabled ? "disable" : "enable";
    setKillSwitchEnabled(!killSwitchEnabled); // Optimistic UI update
    try {
      await fetch(`/api/network/killswitch/${action}`, { method: "POST" });
    } catch (e) {
      console.error(e);
      setKillSwitchEnabled(killSwitchEnabled); // Revert on failure
    }
  };

  const setDnsMode = async (mode: string) => {
    setActiveDnsMode(mode); // Optimistic
    try {
      await fetch("/api/dns-mode", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ mode })
      });
    } catch (e) {
      console.error(e);
    }
  };

  return (
    <div className="flex flex-col h-screen bg-gray-900 text-white">
      {/* Header */}
      <header className="flex justify-between items-center p-4 bg-[#050505] border-b border-gray-800">
        <div className="flex items-center gap-3">
          <div className="w-8 h-8 bg-[#ff5500] rounded-full flex items-center justify-center">
            <PieChart className="w-5 h-5 text-black" />
          </div>
          <span className="font-bold text-xl tracking-tight">Privacy Pi</span>
        </div>

        {/* Connection status (Kill Switch) */}
        <div className="flex items-center gap-4">
          <button
            className={`px-6 py-2 rounded-full flex items-center gap-2 font-medium transition-colors text-sm ${killSwitchEnabled
                ? "bg-[#ff5500] text-black hover:bg-[#ff6600]"
                : "bg-gray-800 text-gray-300 hover:bg-gray-700"
              }`}
            onClick={toggleKillSwitch}
          >
            <Power className="w-4 h-4" />
            <span>{killSwitchEnabled ? "KILL SWITCH ACTIVE" : "KILL SWITCH OFF"}</span>
          </button>
        </div>
      </header>

      <div className="flex flex-1 overflow-hidden">
        {/* Sidebar */}
        <aside className="w-64 bg-[#0a0a0a] border-r border-gray-800 flex flex-col z-10">
          {/* Tabs */}
          <div className="flex border-b border-gray-800">
            <button
              className={`flex-1 py-3 text-xs font-medium uppercase tracking-wider transition-colors border-r border-gray-800 ${activeTab === "modes"
                  ? "text-[#ff5500] bg-[#111] border-b-2 border-b-[#ff5500]"
                  : "text-gray-500 hover:text-gray-300 hover:bg-[#111]"
                }`}
              onClick={() => setActiveTab("modes")}
            >
              Profiles
            </button>
            <button
              className={`flex-1 py-3 text-xs font-medium uppercase tracking-wider transition-colors ${activeTab === "adblocker"
                  ? "text-[#ff5500] bg-[#111] border-b-2 border-b-[#ff5500]"
                  : "text-gray-500 hover:text-gray-300 hover:bg-[#111]"
                }`}
              onClick={() => setActiveTab("adblocker")}
            >
              Ad Blocker
            </button>
          </div>

          {/* Quick DNS action buttons */}
          <div className="flex p-3 gap-2 border-b border-gray-800 bg-[#050505]">
            <button
              onClick={() => setDnsMode("recursive")}
              title="Standard Recursive DNS"
              className={`flex-1 py-2 rounded-md flex items-center justify-center text-xs transition-colors border ${activeDnsMode === "recursive" ? "bg-[#ff5500]/10 border-[#ff5500] text-[#ff5500]" : "bg-gray-800 border-gray-700 text-gray-400 hover:bg-gray-700"
                }`}
            >
              <Network className="w-4 h-4" />
            </button>
            <button
              onClick={() => setDnsMode("dot")}
              title="DNS over TLS (Quad9/Cloudflare)"
              className={`flex-1 py-2 rounded-md flex items-center justify-center text-xs transition-colors border ${activeDnsMode === "dot" ? "bg-[#ff5500]/10 border-[#ff5500] text-[#ff5500]" : "bg-gray-800 border-gray-700 text-gray-400 hover:bg-gray-700"
                }`}
            >
              <Lock className="w-4 h-4" />
            </button>
            <button
              onClick={() => setDnsMode("doh")}
              title="DNS over HTTPS (Cloudflared Proxy)"
              className={`flex-1 py-2 rounded-md flex items-center justify-center text-xs transition-colors border ${activeDnsMode === "doh" ? "bg-[#ff5500]/10 border-[#ff5500] text-[#ff5500]" : "bg-gray-800 border-gray-700 text-gray-400 hover:bg-gray-700"
                }`}
            >
              <Shield className="w-4 h-4" />
            </button>
          </div>

          {/* Content based on active tab */}
          <div className="flex-1 overflow-y-auto">
            {activeTab === "modes" && <PrivacyModes selectedMode={activePrivacyMode} onModeSelect={setActivePrivacyMode} />}
            {activeTab === "adblocker" && <AdBlocker />}
          </div>
        </aside>

        {/* Main content area */}
        <main className="flex-1 relative bg-gray-900 flex flex-col">
          {/* Top Map / Dashboard Area */}
          <div className="flex-1 overflow-hidden">
            <NetworkMap />
          </div>

          {/* Bottom Connection info panel */}
          <div className="h-48 border-t border-gray-800 bg-[#0a0a0a] p-4 flex">
            <div className="w-1/3 border-r border-gray-800 pr-4 flex flex-col justify-center">
              <div className="text-xl font-light mb-1 text-gray-300">
                <span className="font-bold text-white capitalize">{activePrivacyMode || "Loading..."}</span> Mode Active
              </div>
              <div className="text-xs text-[#ff5500] flex items-center gap-1 mt-2">
                <Lock className="w-3 h-3" />
                DNS: {activeDnsMode.toUpperCase()} Routing
              </div>
            </div>
            <div className="flex-1 pl-4">
              <ConnectionStats />
            </div>
          </div>
        </main>
      </div>
    </div>
  );
}
