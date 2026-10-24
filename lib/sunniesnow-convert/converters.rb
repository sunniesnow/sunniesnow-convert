# frozen_string_literal: true

require 'sunniesnow-convert/converters/base'
require 'sunniesnow-convert/converters/cos'
require 'sunniesnow-convert/converters/cytus'
require 'sunniesnow-convert/converters/cytus2'
require 'sunniesnow-convert/converters/lyrica'
require 'sunniesnow-convert/converters/phd'
require 'sunniesnow-convert/converters/ravon'
require 'sunniesnow-convert/converters/tanbeat'

def (Sunniesnow::Convert::Converter).for game, **opts
	case game
	when 'cos'
		Sunniesnow::Convert::CircleOfSparks.new **opts
	when 'cytus'
		Sunniesnow::Convert::Cytus.new **opts
	when 'cytus2'
		Sunniesnow::Convert::Cytus2.new **opts
	when 'lyrica'
		Sunniesnow::Convert::Lyrica.new **opts
	when 'phd'
		Sunniesnow::Convert::PHDiver.new **opts
	when 'ravon'
		Sunniesnow::Convert::Ravon.new **opts
	when 'tanbeat'
		Sunniesnow::Convert::Tanbeat.new **opts
	end
end
