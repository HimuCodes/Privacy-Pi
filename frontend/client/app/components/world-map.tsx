"use client"

import { useEffect, useRef, useState } from "react"
import * as d3 from "d3"
import * as topojson from "topojson-client"

const Globe = ({ size, selectedCountry }) => {
  const [geoJson, setGeoJson] = useState(null)
  const [rotation, setRotation] = useState([0, 0])
  const [hoveredCountry, setHoveredCountry] = useState(null)
  const [hoverPosition, setHoverPosition] = useState(null)
  const svgRef = useRef()
  const isDragging = useRef(false)
  const velocity = useRef([0.5, 0]) // Initial rotation velocity
  const lastPos = useRef(null)
  const animationFrame = useRef(null)

  // VPN animation states
  const [vpnCountries, setVpnCountries] = useState([])
  const [currentVpnIndex, setCurrentVpnIndex] = useState(0)
  const [vpnConnection, setVpnConnection] = useState(null)
  const [showVpnAnimation, setShowVpnAnimation] = useState(false) // Initially set to false
  const [connectionHistory, setConnectionHistory] = useState([])
  const [particles, setParticles] = useState([])
  const [jumpingPackets, setJumpingPackets] = useState([])
  const vpnAnimationTimer = useRef(null)
  const particleTimer = useRef(null)
  const jumpingPacketTimer = useRef(null)

  // NEW: IP address state
  const [ipAddress, setIpAddress] = useState("0.0.0.0")
  const [countryIpHistory, setCountryIpHistory] = useState([])

  // List of country codes for VPN animation
  const vpnCountryCodes = ["USA", "GBR", "DEU", "JPN", "AUS", "CAN", "FRA", "IND", "BRA", "SGP"]

  useEffect(() => {
    fetch("https://cdn.jsdelivr.net/npm/world-atlas@2/countries-110m.json")
      .then((response) => response.json())
      .then((worldData) => {
        const countries = topojson.feature(worldData, worldData.objects.countries)
        setGeoJson(countries)

        // Initialize VPN countries after loading the map
        initializeVpnCountries(countries)
      })

    return () => {
      if (animationFrame.current) {
        cancelAnimationFrame(animationFrame.current)
      }
      if (vpnAnimationTimer.current) {
        clearTimeout(vpnAnimationTimer.current)
      }
      if (particleTimer.current) {
        clearInterval(particleTimer.current)
      }
      if (jumpingPacketTimer.current) {
        clearInterval(jumpingPacketTimer.current)
      }
    }
  }, [])

  useEffect(() => {
    if (geoJson) {
      animateRotation();
    }
  }, [geoJson]);

  // Initialize VPN countries from the loaded GeoJSON
  const initializeVpnCountries = (countries) => {
    // Filter features to match our VPN country codes
    const vpnFeatures = countries.features.filter((feature) => vpnCountryCodes.includes(feature.id))

    // If we couldn't find exact matches, just use the first few countries
    const selectedCountries = vpnFeatures.length > 0 ? vpnFeatures : countries.features.slice(0, 10)

    setVpnCountries(selectedCountries)
  }

  // Animation loop for smooth rotation
  const animateRotation = () => {
    if (!isDragging.current) {
      setRotation(([lon, lat]) => {
        const newLon = lon + velocity.current[0]
        return [newLon % 360, lat]
      })
    }

    animationFrame.current = requestAnimationFrame(animateRotation)
  }

  // Function to generate a random IP address
  const generateRandomIp = () => {
    return Array.from({ length: 4 }, () => Math.floor(Math.random() * 256)).join(".")
  }

  const renderCountries = (geoJson, geoGenerator) => {
    if (!geoJson || !geoJson.features || geoJson.features.length === 0) {
      return (
        <text x="50%" y="50%" textAnchor="middle" style={{ fill: "white" }}>
          Loading...
        </text>
      )
    }

    return geoJson.features.map((feature, i) => {
      const centroid = geoGenerator.centroid(feature);
      // Check if the current feature's ISO country code matches the selected country
      const isSelected = selectedCountry && feature.id === selectedCountry.toUpperCase();
      // Check if this is a VPN country
      const isVpnCountry = vpnCountries.some((c) => c.id === feature.id);

      return (
        <path
          key={i}
          d={geoGenerator(feature)}
          style={{
            ...(isSelected ? styles.selectedCountry : isVpnCountry ? styles.vpnCountry : hoveredCountry === feature.properties.name
              ? styles.hoveredCountry
              : styles.border),
            cursor: isVpnCountry ? "pointer" : "default", // Change cursor on VPN countries
          }}
          onMouseEnter={() => {
            setHoveredCountry(feature.properties.name);
            setHoverPosition({ x: centroid[0], y: centroid[1] });
          }}
          onMouseLeave={() => {
            setHoveredCountry(null);
            setHoverPosition(null);
          }}
        />
      );
    });
  }

  // VPN animation logic
  useEffect(() => {
    if (!geoJson || vpnCountries.length === 0) return

    const projection = d3.geoOrthographic().fitSize([size, size], geoJson).rotate(rotation);
    const geoGenerator = d3.geoPath().projection(projection);

    const animateVpn = () => {
      if (!showVpnAnimation) return; // Stop if animation is paused

      const nextIndex = (currentVpnIndex + 1) % vpnCountries.length;
      const sourceCountry = vpnCountries[currentVpnIndex];
      const targetCountry = vpnCountries[nextIndex];

      if (sourceCountry && targetCountry) {
        const sourcePoint = geoGenerator.centroid(sourceCountry);
        const targetPoint = geoGenerator.centroid(targetCountry);

        // Only create connection if both points are visible
        if (!isNaN(sourcePoint[0]) && !isNaN(targetPoint[0])) {
          // Generate IP address and update history BEFORE starting the jump.
          const newIp = generateRandomIp();
          setIpAddress(newIp);

          setCountryIpHistory((prevHistory) => [
            ...prevHistory,
            { country: targetCountry.properties.name, ip: newIp },
          ]);

          // Start the jumping line animation
          const newPacket = {
            id: Date.now() + Math.random(),
            source: sourcePoint,
            target: targetPoint,
            progress: 0,
            color: "#00FFFF", // Fixed color
            thickness: 3, // Fixed thickness
            amplitude: 15 + Math.random() * 20, // Random amplitude
            frequency: 1 + Math.random() * 2, // Random frequency
            phase: Math.random() * Math.PI, // Random phase,
          };

          setJumpingPackets([newPacket]); // Start with one packet

          // Clear existing timer, then set a new one.
          if (jumpingPacketTimer.current) {
            clearInterval(jumpingPacketTimer.current);
          }

          let reachedTarget = false; // Track if the line reached the target

          // start animation
          const updateJumpingPackets = () => {
            setJumpingPackets((prev) => {
              const updatedPackets = prev.map((packet) => ({
                ...packet,
                progress: packet.progress + 0.025, // Faster animation
              })).filter((packet) => {
                if (packet.progress >= 1) {
                  reachedTarget = true; // Line reached the target
                }
                return packet.progress <= 1;
              });

              // When an animation completes, schedule the next VPN country.
              if (updatedPackets.length === 0 && reachedTarget) {
                reachedTarget = false; // Reset flag

                // Move to the next country after a delay
                setTimeout(() => {
                  setCurrentVpnIndex(nextIndex);
                }, 2500); // Reduced delay
              }
              return updatedPackets;
            });
          };

          // Update the jumping packets periodically
          jumpingPacketTimer.current = setInterval(updateJumpingPackets, 15); // faster

        } else {
          // If points aren't visible, move to next country directly
          setCurrentVpnIndex(nextIndex);
        }
      }
    };

    const scheduleNextVpnConnection = () => {
      if (vpnAnimationTimer.current) {
        clearTimeout(vpnAnimationTimer.current);
      }

      if (currentVpnIndex >= 5) {
        // Stop the VPN after connecting to 6 countries (0-5)
        setShowVpnAnimation(false);
        return;
      }

      vpnAnimationTimer.current = setTimeout(() => {
        if (currentVpnIndex < 6) { // Only move if haven't reached limit
          setCurrentVpnIndex((prevIndex) => (prevIndex + 1) % vpnCountries.length);
        }

        startVpnConnection(); // Start connection to next country
      }, 3500); // Wait 3.5 seconds
    };

    const startVpnConnection = () => {
      if (!showVpnAnimation || currentVpnIndex >= 6) return;

      const nextIndex = (currentVpnIndex + 1) % vpnCountries.length; // Get the next index
      const sourceCountry = vpnCountries[currentVpnIndex];
      const targetCountry = vpnCountries[nextIndex];

      if (sourceCountry && targetCountry) {
        const sourcePoint = geoGenerator.centroid(sourceCountry);
        const targetPoint = geoGenerator.centroid(targetCountry);

        if (!isNaN(sourcePoint[0]) && !isNaN(targetPoint[0])) {
          const newIp = generateRandomIp();
          setIpAddress(newIp);
          setCountryIpHistory((prevHistory) => [
            ...prevHistory,
            { country: targetCountry.properties.name, ip: newIp },
          ]);

          // Start the jumping line animation
          const newPacket = {
            id: Date.now() + Math.random(),
            source: sourcePoint,
            target: targetPoint,
            progress: 0,
            color: "#00FFFF",
            thickness: 3,
            amplitude: 15 + Math.random() * 20,
            frequency: 1 + Math.random() * 2,
            phase: Math.random() * Math.PI,
          };

          setJumpingPackets([newPacket]);

          if (jumpingPacketTimer.current) {
            clearInterval(jumpingPacketTimer.current);
          }

          let reachedTarget = false;

          const updateJumpingPackets = () => {
            setJumpingPackets((prev) => {
              const updatedPackets = prev
                .map((packet) => ({
                  ...packet,
                  progress: packet.progress + 0.025,
                }))
                .filter((packet) => {
                  if (packet.progress >= 1) {
                    reachedTarget = true;
                  }
                  return packet.progress <= 1;
                });

              if (updatedPackets.length === 0 && reachedTarget) {
                reachedTarget = false;
              }
              return updatedPackets;
            });
          };

          jumpingPacketTimer.current = setInterval(updateJumpingPackets, 15);
        } else {
          // Move to the next country immediately if source/target is not visible
          setCurrentVpnIndex(nextIndex);
        }
      }
      if (currentVpnIndex < 5 && showVpnAnimation) {
        scheduleNextVpnConnection(); // Schedule next connection after each one
      } else {
        setShowVpnAnimation(false);
        return;
      }
    };

    // Initial Trigger for VPN Animation
    if (showVpnAnimation) {
      // Reset the country index when restarting
      setCurrentVpnIndex(0);
      startVpnConnection(); // Start the animation chain
    }

    // Cleanup
    return () => {
      if (jumpingPacketTimer.current) {
        clearInterval(jumpingPacketTimer.current);
      }
      if (vpnAnimationTimer.current) {
        clearTimeout(vpnAnimationTimer.current);
      }
    };
  }, [geoJson, vpnCountries, currentVpnIndex, rotation, showVpnAnimation, size]);

  const renderJumpingPackets = () => {
    return jumpingPackets.map((packet) => {
      const { id, source, target, progress, color, thickness, amplitude, frequency, phase } = packet;

      // Calculate the intermediate points of the jump
      const x = source[0] + (target[0] - source[0]) * progress;
      const y = source[1] + (target[1] - source[1]) * progress;

      // Apply a sinusoidal wave for a more natural jump
      const offsetY = amplitude * Math.sin(frequency * Math.PI * progress + phase);

      // Use source and target points directly, and calculate an arc that changes over time.
      const midX = (source[0] + target[0]) / 2;
      const midY = (source[1] + target[1]) / 2 - 30 + offsetY; // Vertical offset for jumping.

      // Quadratic Bezier curve for smooth animation
      const pathData = `M ${source[0]},${source[1]} Q ${midX},${midY} ${target[0]},${target[1]}`;

      return (
        <g key={id} className="jumping-packet">
          <path
            d={pathData}
            stroke={color}
            strokeWidth={thickness}
            fill="none"
            style={{
              transition: "stroke-dashoffset 0.15s ease-in-out", // Reduced duration
              strokeDasharray: "10, 5",
              strokeDashoffset: 10 - progress * 10,
            }}
          />
        </g>
      );
    });
  };

  // NEW: Function to render historical connection lines
  const renderConnectionHistory = () => {
    const projection = d3.geoOrthographic().fitSize([size, size], geoJson).rotate(rotation);
    const geoGenerator = d3.geoPath().projection(projection);

    return countryIpHistory.slice(0, -1).map((connection, index) => {  // Don't draw a line from the very last connection
      const sourceCountry = vpnCountries.find(c => c.properties.name === connection.country);  // Find country that matches,  Adapt this logic as needed to match previous countries from countryIpHistory if needed
      const targetCountry = countryIpHistory[index + 1] ? vpnCountries.find(c => c.properties.name === countryIpHistory[index + 1].country) : null;  // Find the next country to connect to, and only draw a line if that next country exists.

      if (!sourceCountry || !targetCountry) return null; // Skip if either country is not found

      const sourcePoint = geoGenerator.centroid(sourceCountry);
      const targetPoint = geoGenerator.centroid(targetCountry);

      // Check if both points are valid numbers before drawing
      if (isNaN(sourcePoint[0]) || isNaN(targetPoint[0])) return null;

      return (
        <line
          key={`history-${index}`}
          x1={sourcePoint[0]}
          y1={sourcePoint[1]}
          x2={targetPoint[0]}
          y2={targetPoint[1]}
          stroke="rgba(0,255,255,0.2)"
          strokeWidth={2}
        />
      );
    });
  };

  const toggleVpnAnimation = () => {
    setShowVpnAnimation((prev) => !prev)
    setCurrentVpnIndex(0) // Reset to first country
    setJumpingPackets([])  // Clear existing packets
    setCountryIpHistory([])
    setIpAddress("0.0.0.0")
  }

  const handleMouseDown = (event) => {
    isDragging.current = true
    lastPos.current = { x: event.clientX, y: event.clientY }
  }

  const handleMouseMove = (event) => {
    if (!isDragging.current) return

    const dx = event.clientX - lastPos.current.x
    const dy = event.clientY - lastPos.current.y

    // Adjust rotation speed as needed
    const sensitivity = 0.2

    setRotation(([lon, lat]) => {
      const newLon = lon + dx * sensitivity
      const newLat = Math.max(-90, Math.min(90, lat - dy * sensitivity)) // Limit latitude
      return [newLon, newLat]
    })

    lastPos.current = { x: event.clientX, y: event.clientY }
  }

  const handleMouseUp = () => {
    isDragging.current = false
  }

  const handleMouseLeave = () => {
    isDragging.current = false
  }

  return (
    <div style={styles.container}>
      <div style={styles.leftPanel}>
        {/* NEW: Country IP History Table */}
        {showVpnAnimation && (
          <table style={styles.ipHistoryTable}>
            <thead>
              <tr>
                <th>Location</th>
                <th>IP Address</th>
              </tr>
            </thead>
            <tbody>
              {countryIpHistory.map((item, index) => (
                <tr key={index} style={styles.tableRow}>
                  <td style={styles.tableCell}>{item.country}</td>
                  <td style={styles.tableCell}>{item.ip}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        {/* NEW: Display the IP address */}
        {showVpnAnimation && (
          <div style={styles.ipDisplay}>
            Current IP: <span style={styles.ipAddressText}>{ipAddress}</span>
          </div>
        )}
      </div>
      <svg
        ref={svgRef}
        width={size}
        height={size}
        style={styles.svg}
        onMouseDown={handleMouseDown}
        onMouseMove={handleMouseMove}
        onMouseUp={handleMouseUp}
        onMouseLeave={handleMouseLeave}
      >
        <defs>
          <filter id="glow" x="-30%" y="-30%" width="160%" height="160%">
            <feGaussianBlur stdDeviation="4" result="blur" />
            <feComposite in="SourceGraphic" in2="blur" operator="over" />
          </filter>

          <radialGradient id="vpnNodeGradient" cx="50%" cy="50%" r="50%" fx="50%" fy="50%">
            <stop offset="0%" stopColor="#00FFFF" stopOpacity="0.8" />
            <stop offset="100%" stopColor="#00FFFF" stopOpacity="0" />
          </radialGradient>
        </defs>

        <g>
          {geoJson && (
            renderCountries(geoJson, d3.geoPath().projection(d3.geoOrthographic().fitSize([size, size], geoJson).rotate(rotation)))
          )}
        </g>

        {/* VPN network nodes */}
        {showVpnAnimation && geoJson && vpnCountries.map((country) => {
          const projection = d3.geoOrthographic().fitSize([size, size], geoJson).rotate(rotation);
          const geoGenerator = d3.geoPath().projection(projection);
          const centroid = geoGenerator.centroid(country)
          if (isNaN(centroid[0])) return null // Skip if not visible

          return (
            <g key={`node-${country.id}`}>
              <circle cx={centroid[0]} cy={centroid[1]} r={8} fill="url(#vpnNodeGradient)" style={styles.vpnNode} />
              <circle cx={centroid[0]} cy={centroid[1]} r={4} fill="#00FFFF" style={styles.vpnNodeCore} />
            </g>
          )
        })}

        {/* Render historical connections */}
        {showVpnAnimation && renderConnectionHistory()}

        {/* Render jumping packets */}
        {showVpnAnimation && renderJumpingPackets()}

        {hoveredCountry && hoverPosition && (
          <g>
            <circle cx={hoverPosition.x} cy={hoverPosition.y} r="5" fill="gold" stroke="black" strokeWidth="2" />
            <text x={hoverPosition.x} y={hoverPosition.y - 10} style={styles.fancyText}>
              {hoveredCountry}
            </text>
          </g>
        )}
      </svg>


      <div style={styles.controls}>
        <button style={styles.button} onClick={toggleVpnAnimation}>
          {showVpnAnimation ? "Pause VPN" : "Start VPN"}
        </button>
      </div>
    </div>
  )
}

export default function App() {
  return (
    <div style={styles.background}>
      <h2 style={styles.title}></h2>
      <Globe size={450} />
    </div>
  )
}

// Styles
const styles = {
  background: {
    background:
      "url('https://facts.net/wp-content/uploads/2023/08/18-astounding-facts-about-space-1692752239.jpg') no-repeat center center/cover",
    height: "100vh",
    display: "flex",
    flexDirection: "column",
    alignItems: "center",
    justifyContent: "flex-start",
    paddingTop: "50px",
  },
  container: {
    textAlign: "center",
    position: "relative",
    marginTop: "-40px",
    display: "flex",
    flexDirection: "row", // Arrange side by side
  },
  leftPanel: {
    width: "250px", // Adjust as needed
    textAlign: "left",
    padding: "20px",
  },
  title: {
    fontFamily: "Poppins, sans-serif",
    fontSize: "22px",
    fontWeight: "bold",
    color: "#fff",
    marginBottom: "20px",
  },
  svg: {
    display: "block",
    margin: "0 auto",
    background: "radial-gradient(circle, #081c4a, #000a33)",
    borderRadius: "50%",
    boxShadow: "0px 0px 20px rgba(7, 132, 181, 0.6)",
    touchAction: "none",
  },
  border: {
    fill: "#002244",
    stroke: "#D3E9FF",
    strokeWidth: 0.8,
    transition: "fill 0.3s ease-in-out, stroke 0.3s ease-in-out",
  },
  hoveredCountry: {
    fill: "rgba(7, 132, 181, 0.8)",
    stroke: "#fff",
    strokeWidth: 1.2,
    filter: "drop-shadow(0px 0px 10px #D3E9FF)",
  },
  fancyText: {
    fontFamily: "Poppins, sans-serif",
    fontSize: "16px",
    fontWeight: "bold",
    fill: "#FFD700",
    textAnchor: "middle",
    pointerEvents: "none",
    textShadow: "2px 2px 10px rgba(0, 0, 0, 0.8)",
  },
  loadingText: {
    textAlign: "center",
    fontSize: "18px",
    color: "#fff",
  },
  selectedCountry: {
    fill: "rgba(255, 255, 0, 0.7)", // Highlight color for the selected country
    stroke: "#fff",
    strokeWidth: 1.5,
    filter: "drop-shadow(0px 0px 10px yellow)",
  },
  vpnCountry: {
    fill: "rgba(0, 255, 255, 0.3)", // Cyan color for VPN countries
    stroke: "#00FFFF",
    strokeWidth: 1.2,
    filter: "drop-shadow(0px 0px 8px rgba(0, 255, 255, 0.6))",
  },
  vpnPacket: {
    filter: "drop-shadow(0px 0px 8px cyan)",
  },
  jumpingPacket: {
    filter: "drop-shadow(0px 0px 10px cyan)",
  },
  vpnText: {
    fontFamily: "Poppins, sans-serif",
    fontSize: "12px",
    fontWeight: "bold",
    fill: "#00FFFF",
    textAnchor: "middle",
    pointerEvents: "none",
    textShadow: "1px 1px 5px rgba(0, 0, 0, 0.8)",
  },
  vpnNode: {
    filter: "url(#glow)",
    animation: "pulse 2s infinite alternate",
  },
  vpnNodeCore: {
    filter: "url(#glow)",
  },
  particle: {
    filter: "drop-shadow(0px 0px 3px cyan)",
  },
  controls: {
    marginTop: "20px",
  },
  button: {
    background: "rgba(0, 255, 255, 0.2)",
    border: "1px solid #00FFFF",
    color: "#00FFFF",
    padding: "8px 16px",
    borderRadius: "20px",
    cursor: "pointer",
    fontFamily: "Poppins, sans-serif",
    fontSize: "14px",
    transition: "all 0.3s ease",
    boxShadow: "0px 0px 10px rgba(0, 255, 255, 0.4)",
    outline: "none",
  },
  ipDisplay: {
    marginTop: "10px",
    color: "#fff",
    fontFamily: "Poppins, sans-serif",
    fontSize: "16px",
    textAlign: "left",
  },
  ipAddressText: {
    fontWeight: "bold",
    color: "#00FFFF",
  },
  ipHistoryTable: {
    width: "100%",
    borderCollapse: "collapse",
    color: "#fff",
    fontFamily: "Poppins, sans-serif",
    fontSize: "14px",
    textAlign: "left",
  },
  tableRow: {
    "&:nth-child(even)": {
      background: "rgba(0, 255, 255, 0.05)", // Subtle background for even rows
    },
  },
  tableCell: {
    border: "1px solid rgba(0, 255, 255, 0.3)",
    padding: "8px",
    textAlign: "left",
  },
}