"use client"

import { useState, useEffect } from "react"
import { Shield, RefreshCw, Layers, Slash, Globe } from "lucide-react"

interface PiHoleStats {
  domains_being_blocked: number
  dns_queries_today: number
  ads_blocked_today: number
  ads_percentage_today: number
  unique_domains: number
  queries_forwarded: number
  queries_cached: number
  clients_ever_seen: number
  unique_clients: number
  dns_queries_all_types: number
  reply_NODATA: number
  reply_NXDOMAIN: number
  reply_CNAME: number
  reply_IP: number
  privacy_level: number
  status: string
  gravity_last_updated: {
    file_exists: boolean
    absolute: number
    relative: { days: number; hours: number; minutes: number }
  }
}

export default function AdBlocker() {
  const [stats, setStats] = useState<PiHoleStats | null>(null)
  const [loading, setLoading] = useState(true)
  const [updating, setUpdating] = useState(false)
  const [updateMsg, setUpdateMsg] = useState("")

  const fetchStats = async () => {
    try {
      const res = await fetch("/api/pihole/stats")
      if (res.ok) {
        const data = await res.json()
        if (!data.error) setStats(data)
      }
    } catch (e) {
      console.error("Failed to fetch pihole stats:", e)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    fetchStats()
    const interval = setInterval(fetchStats, 5000)
    return () => clearInterval(interval)
  }, [])

  const triggerUpdate = async () => {
    setUpdating(true)
    setUpdateMsg("Triggered in background...")
    try {
      await fetch("/api/pihole/update-lists", { method: "POST" })
    } catch (e) {
      console.error(e)
    } finally {
      setTimeout(() => {
        setUpdating(false)
        setUpdateMsg("")
      }, 5000)
    }
  }

  const formatNumber = (num: number) => new Intl.NumberFormat().format(num || 0)

  return (
    <div className="flex flex-col h-full bg-[#0a0a0a] text-gray-300">
      <div className="p-4 border-b border-gray-800">
        <div className="flex items-center justify-between mb-4">
          <div className="flex items-center gap-2">
            <Shield className="w-5 h-5 text-[#ff5500]" />
            <span className="font-medium">Pi-hole Statistics</span>
          </div>
          <button
            onClick={triggerUpdate}
            disabled={updating}
            className="flex items-center gap-1 text-xs bg-gray-800 hover:bg-gray-700 px-2 py-1 rounded transition disabled:opacity-50"
          >
            <RefreshCw className={`w-3 h-3 ${updating ? "animate-spin" : ""}`} />
            {updating ? "Updating..." : "Update Adlists"}
          </button>
        </div>
        {updateMsg && <div className="text-xs text-green-500 mb-2">{updateMsg}</div>}

        {loading && !stats ? (
          <div className="text-center py-8 text-gray-500">Loading Pi-hole data...</div>
        ) : stats ? (
          <div className="grid grid-cols-2 gap-3 mb-4">
            <div className="bg-[#111] p-3 rounded-md">
              <div className="flex items-center gap-2 mb-1">
                <Globe className="w-4 h-4 text-gray-400" />
                <span className="text-xs text-gray-400">Total Queries</span>
              </div>
              <div className="text-xl font-bold">{formatNumber(stats.dns_queries_today)}</div>
            </div>
            <div className="bg-[#111] p-3 rounded-md">
              <div className="flex items-center gap-2 mb-1">
                <Slash className="w-4 h-4 text-[#ff5500]" />
                <span className="text-xs text-gray-400">Blocked Today</span>
              </div>
              <div className="text-xl font-bold text-[#ff5500]">
                {formatNumber(stats.ads_blocked_today)}
              </div>
              <div className="text-xs text-[#ff5500]/70 mt-1">
                {stats.ads_percentage_today?.toFixed(1)}% of all traffic
              </div>
            </div>
          </div>
        ) : (
          <div className="text-center py-8 text-red-500">Could not connect to Pi-hole API</div>
        )}
      </div>

      {stats && (
        <div className="flex-1 overflow-y-auto p-4">
          <div className="bg-[#111] rounded-md p-4 mb-4">
            <div className="flex items-center gap-2 mb-3">
              <Layers className="w-4 h-4 text-blue-400" />
              <span className="font-medium text-sm text-gray-200">Gravity Engine</span>
            </div>
            <div className="space-y-3">
              <div className="flex justify-between items-center text-sm">
                <span className="text-gray-400">Domains on Blocklist</span>
                <span className="font-bold text-white">{formatNumber(stats.domains_being_blocked)}</span>
              </div>
              <div className="flex justify-between items-center text-sm">
                <span className="text-gray-400">Status</span>
                <span className="text-green-500 capitalize">{stats.status}</span>
              </div>
              <div className="flex justify-between items-center text-sm">
                <span className="text-gray-400">Last Updated</span>
                <span className="text-gray-300">
                  {stats.gravity_last_updated?.relative?.days}d {stats.gravity_last_updated?.relative?.hours}h {stats.gravity_last_updated?.relative?.minutes}m ago
                </span>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  )
}