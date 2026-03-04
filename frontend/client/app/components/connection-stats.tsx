"use client"

import { useState, useEffect } from "react"
import { Activity, Download, Upload, Zap } from "lucide-react"

interface VnStatData {
  jsonversion: string
  vnstatversion: string
  interfaces: {
    name: string
    traffic: {
      total: { rx: number; tx: number }
      days: { date: { year: number; month: number; day: number }; rx: number; tx: number }[]
    }
  }[]
}

interface SpeedtestResult {
  download: number
  upload: number
  ping: number
  server: { name: string; location: string }
}

export default function ConnectionStats() {
  const [data, setData] = useState<VnStatData | null>(null)
  const [speedtest, setSpeedtest] = useState<SpeedtestResult | null>(null)
  const [testing, setTesting] = useState(false)
  const [error, setError] = useState("")

  const fetchBandwidth = async () => {
    try {
      const res = await fetch("/api/stats/bandwidth")
      if (res.ok) {
        const json = await res.json()
        if (!json.error) setData(json)
      }
    } catch (e) {
      console.error(e)
    }
  }

  useEffect(() => {
    fetchBandwidth()
    const interval = setInterval(fetchBandwidth, 10000)
    return () => clearInterval(interval)
  }, [])

  const runSpeedtest = async () => {
    setTesting(true)
    setError("")
    setSpeedtest(null)
    try {
      const res = await fetch("/api/stats/speedtest")
      const json = await res.json()
      if (json.error) {
        setError(json.error)
      } else {
        setSpeedtest(json)
      }
    } catch (e) {
      setError("Speedtest failed to execute")
    } finally {
      setTesting(false)
    }
  }

  const formatBytes = (bytes: number) => {
    if (bytes === 0) return "0 B"
    const k = 1024
    const sizes = ["B", "KB", "MB", "GB", "TB"]
    const i = Math.floor(Math.log(bytes) / Math.log(k))
    return parseFloat((bytes / Math.pow(k, i)).toFixed(2)) + " " + sizes[i]
  }

  // Get primary interface (eth0 or wlan0 usually)
  const iface = data?.interfaces?.find(i => i.name !== "lo")
  const today = iface?.traffic?.days?.slice(-1)[0]

  return (
    <div className="space-y-3">
      <div className="flex justify-between items-center mb-2">
        <div className="flex items-center gap-2">
          <Activity className="w-4 h-4 text-gray-400" />
          <span className="text-xs text-gray-400 font-medium uppercase tracking-wider">Bandwidth Usage (Today)</span>
        </div>
        <button
          onClick={runSpeedtest}
          disabled={testing}
          className="flex items-center gap-1 text-[10px] bg-gray-700 hover:bg-gray-600 px-2 py-1 rounded transition disabled:opacity-50"
        >
          <Zap className={`w-3 h-3 ${testing ? "animate-pulse text-yellow-500" : "text-gray-300"}`} />
          {testing ? "Testing..." : "Speedtest"}
        </button>
      </div>

      <div className="grid grid-cols-2 gap-4">
        <div className="bg-[#111] p-2 rounded flex flex-col items-center justify-center">
          <div className="flex items-center gap-1 mb-1">
            <Download className="w-3 h-3 text-blue-400" />
            <span className="text-xs text-gray-400">Download</span>
          </div>
          <span className="font-mono text-sm">{formatBytes(today?.rx || 0)}</span>
        </div>
        <div className="bg-[#111] p-2 rounded flex flex-col items-center justify-center">
          <div className="flex items-center gap-1 mb-1">
            <Upload className="w-3 h-3 text-purple-400" />
            <span className="text-xs text-gray-400">Upload</span>
          </div>
          <span className="font-mono text-sm">{formatBytes(today?.tx || 0)}</span>
        </div>
      </div>

      {(speedtest || error) && (
        <div className="mt-4 pt-3 border-t border-gray-700">
          <span className="text-xs text-gray-400 font-medium uppercase tracking-wider mb-2 block">Speedtest Results</span>
          {error ? (
            <div className="text-xs text-red-400">{error}</div>
          ) : speedtest ? (
            <div className="grid grid-cols-3 gap-2 text-center text-xs">
              <div>
                <div className="text-gray-500 mb-1">Ping</div>
                <div className="font-mono font-medium">{Math.round(speedtest.ping)} ms</div>
              </div>
              <div>
                <div className="text-gray-500 mb-1">Down</div>
                <div className="font-mono font-medium text-blue-400">{(speedtest.download / 125000).toFixed(1)} Mbps</div>
              </div>
              <div>
                <div className="text-gray-500 mb-1">Up</div>
                <div className="font-mono font-medium text-purple-400">{(speedtest.upload / 125000).toFixed(1)} Mbps</div>
              </div>
            </div>
          ) : null}
        </div>
      )}
    </div>
  )
}

