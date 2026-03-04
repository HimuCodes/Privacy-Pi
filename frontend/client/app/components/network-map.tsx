"use client"

import { useState, useEffect } from "react"
import { Monitor, Smartphone, Globe, ShieldQuestion } from "lucide-react"

interface NetworkClient {
    ip: string
    mac: string
    hostname: string
    source: string // "arp" | "pihole" | "wireguard"
    interface?: string
}

export default function NetworkMap() {
    const [clients, setClients] = useState<NetworkClient[]>([])
    const [loading, setLoading] = useState(true)

    const fetchClients = async () => {
        try {
            const res = await fetch("/api/network/map")
            if (res.ok) {
                const data = await res.json()
                if (!data.error) setClients(data.clients)
            }
        } catch (e) {
            console.error(e)
        } finally {
            setLoading(false)
        }
    }

    useEffect(() => {
        fetchClients()
        const interval = setInterval(fetchClients, 15000) // Refresh every 15s
        return () => clearInterval(interval)
    }, [])

    const getSourceIcon = (source: string) => {
        switch (source) {
            case "pihole": return <span className="text-[10px] px-2 py-0.5 bg-blue-900/30 text-blue-400 rounded">DHCP</span>
            case "wireguard": return <span className="text-[10px] px-2 py-0.5 bg-purple-900/30 text-purple-400 rounded">VPN</span>
            case "arp": return <span className="text-[10px] px-2 py-0.5 bg-gray-800 text-gray-400 rounded">ARP</span>
            default: return <span className="text-[10px] px-2 py-0.5 bg-gray-800 text-gray-400 rounded">UNKNOWN</span>
        }
    }

    const getDeviceIcon = (hostname: string) => {
        const name = hostname.toLowerCase()
        if (name.includes("iphone") || name.includes("pixel") || name.includes("galaxy")) return <Smartphone className="w-5 h-5 text-gray-400" />
        if (name.includes("tv") || name.includes("roku")) return <Monitor className="w-5 h-5 text-gray-400" />
        if (name.includes("?”") || name === "unknown") return <ShieldQuestion className="w-5 h-5 text-gray-500" />
        return <Globe className="w-5 h-5 text-gray-400" />
    }

    if (loading && clients.length === 0) {
        return (
            <div className="flex items-center justify-center h-full text-gray-500">
                Scanning local network...
            </div>
        )
    }

    return (
        <div className="p-6 h-full overflow-y-auto">
            <div className="flex justify-between items-center mb-6">
                <h2 className="text-xl font-bold">Network Map</h2>
                <span className="text-xs bg-gray-800 px-3 py-1 rounded-full text-gray-300">
                    {clients.length} Devices Discovered
                </span>
            </div>

            <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4 pb-20">
                {clients.map((client, i) => (
                    <div key={`${client.mac}-${i}`} className="bg-gray-800/50 hover:bg-gray-800 border border-gray-700 p-4 rounded-lg transition">
                        <div className="flex justify-between items-start mb-3">
                            <div className="flex items-center gap-3">
                                <div className="p-2 bg-gray-900 rounded-lg">
                                    {getDeviceIcon(client.hostname)}
                                </div>
                                <div>
                                    <div className="font-medium truncate max-w-[150px]">{client.hostname}</div>
                                    <div className="font-mono text-xs text-blue-400 mt-1">{client.ip}</div>
                                </div>
                            </div>
                            {getSourceIcon(client.source)}
                        </div>

                        <div className="flex justify-between text-xs text-gray-500 border-t border-gray-700/50 pt-3 mt-3">
                            <span className="font-mono">{client.mac}</span>
                            {client.interface && <span>{client.interface}</span>}
                        </div>
                    </div>
                ))}
                {clients.length === 0 && !loading && (
                    <div className="text-gray-500 col-span-3 text-center py-10">No connected devices found</div>
                )}
            </div>
        </div>
    )
}
