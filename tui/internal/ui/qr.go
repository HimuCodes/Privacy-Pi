package ui

import (
	"encoding/base64"
	"image"
	"image/png"
	"strings"

	// Register PNG decoder
	_ "image/png"
)

// RenderQRToTerminal converts a base64-encoded PNG QR code to Unicode block characters
// for display in the terminal. Uses Unicode block elements for 2x density.
func RenderQRToTerminal(base64Data string) string {
	// Strip data URL prefix if present
	if idx := strings.Index(base64Data, ","); idx != -1 {
		base64Data = base64Data[idx+1:]
	}

	// Decode base64
	imgData, err := base64.StdEncoding.DecodeString(base64Data)
	if err != nil {
		return "Error decoding QR: " + err.Error()
	}

	// Decode PNG
	img, err := png.Decode(strings.NewReader(string(imgData)))
	if err != nil {
		return "Error decoding PNG: " + err.Error()
	}

	return imageToUnicode(img)
}

// imageToUnicode converts an image to Unicode block characters
// Uses upper/lower half blocks to pack 2 vertical pixels per character
func imageToUnicode(img image.Image) string {
	bounds := img.Bounds()
	width := bounds.Max.X - bounds.Min.X

	// Sample every Nth pixel to fit reasonable terminal width
	// QR codes from qrcode library are typically 256x256 or similar
	sampleRate := 1
	if width > 80 {
		sampleRate = width / 40
	}

	var sb strings.Builder

	// Process 2 rows at a time for half-block rendering
	for y := bounds.Min.Y; y < bounds.Max.Y; y += sampleRate * 2 {
		for x := bounds.Min.X; x < bounds.Max.X; x += sampleRate {
			// Get top and bottom pixels
			topDark := isPixelDark(img, x, y)
			bottomDark := false
			if y+sampleRate < bounds.Max.Y {
				bottomDark = isPixelDark(img, x, y+sampleRate)
			}

			// Use Unicode block elements:
			// ▀ (upper half) = top dark, bottom light
			// ▄ (lower half) = top light, bottom dark
			// █ (full block) = both dark
			// " " (space)    = both light
			switch {
			case topDark && bottomDark:
				sb.WriteRune('█')
			case topDark && !bottomDark:
				sb.WriteRune('▀')
			case !topDark && bottomDark:
				sb.WriteRune('▄')
			default:
				sb.WriteRune(' ')
			}
		}
		sb.WriteRune('\n')
	}

	return sb.String()
}

// isPixelDark checks if a pixel is dark (black in QR code)
func isPixelDark(img image.Image, x, y int) bool {
	r, g, b, _ := img.At(x, y).RGBA()
	// Convert to 8-bit and check luminance
	luminance := (0.299*float64(r) + 0.587*float64(g) + 0.114*float64(b)) / 256
	return luminance < 128
}
