"use client"

import React, { useState, useEffect } from 'react';
import { Shield, ShieldAlert, ShieldCheck, ShieldHalf } from 'lucide-react';

interface PrivacyMode {
  id: string;
  name: string;
  description: string;
  ramEstimate: string;
}

interface PrivacyModesProps {
  selectedMode: string | null;
  onModeSelect: (modeId: string) => void;
}

const PrivacyModes: React.FC<PrivacyModesProps> = ({ selectedMode, onModeSelect }) => {
  const [modes, setModes] = useState<PrivacyMode[]>([]);
  const [currentActive, setCurrentActive] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');

  const fetchModes = async () => {
    try {
      const res = await fetch('/api/privacy-mode');
      if (res.ok) {
        const json = await res.json();
        setModes(json.available_modes || []);
        setCurrentActive(json.active_mode);
        if (!selectedMode && json.active_mode) {
          onModeSelect(json.active_mode);
        }
      } else {
        setError('Failed to load modes');
      }
    } catch (e) {
      setError('Cannot connect to router backend');
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    fetchModes();
  }, []);

  const handleSelect = async (modeId: string) => {
    onModeSelect(modeId);
    try {
      await fetch('/api/privacy-mode', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ mode: modeId })
      });
      fetchModes(); // Refresh to ensure it applied
    } catch (e) {
      console.error(e);
    }
  };

  const getIcon = (id: string, color: string) => {
    switch (id) {
      case 'standard': return <Shield size={18} color={color} />;
      case 'enhanced': return <ShieldHalf size={18} color={color} />;
      case 'maximum': return <ShieldCheck size={18} color={color} />;
      case 'paranoid': return <ShieldAlert size={18} color={color} />;
      default: return <Shield size={18} color={color} />;
    }
  };

  if (loading) return <div className="p-4 text-gray-500 text-sm">Loading profiles...</div>;
  if (error) return <div className="p-4 text-red-500 text-sm">{error}</div>;

  return (
    <div style={styles.listContainer}>
      <div className="p-3 text-xs text-gray-400 font-medium uppercase tracking-wider border-b border-gray-800 bg-[#0a0a0a]">
        Router Profiles
      </div>
      {modes.map((mode) => {
        const isSelected = selectedMode === mode.id;
        const isActive = currentActive === mode.id;
        const primaryColor = isActive ? '#ff5500' : (isSelected ? '#fff' : '#888');

        return (
          <div
            key={mode.id}
            style={{
              ...styles.modeItem,
              backgroundColor: isSelected ? '#333' : 'transparent',
              borderLeft: isActive ? '3px solid #ff5500' : '3px solid transparent'
            }}
            onClick={() => handleSelect(mode.id)}
          >
            <div style={styles.modeInfo}>
              <div className="flex items-center justify-center w-8 h-8 rounded bg-gray-800">
                {getIcon(mode.id, primaryColor)}
              </div>
              <div className="flex flex-col">
                <span style={{ color: primaryColor, fontWeight: isActive ? 'bold' : 'normal' }}>
                  {mode.name}
                </span>
                <span className="text-[10px] text-gray-500">{mode.ramEstimate}</span>
              </div>
            </div>
            {isActive && <div className="text-[10px] px-2 py-0.5 bg-[#ff5500]/20 text-[#ff5500] rounded-full">ACTIVE</div>}
          </div>
        );
      })}
    </div>
  );
};

const styles: { [key: string]: React.CSSProperties } = {
  listContainer: {
    width: '250px',
    height: '100%',
    overflowY: 'auto',
    background: '#111',
    color: '#fff',
    borderRight: '1px solid #333',
  },
  modeItem: {
    padding: '12px 10px',
    cursor: 'pointer',
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    borderBottom: '1px solid #222',
    transition: 'background-color 0.2s'
  },
  modeInfo: {
    display: 'flex',
    alignItems: 'center',
    gap: '12px',
  }
};

export default PrivacyModes;