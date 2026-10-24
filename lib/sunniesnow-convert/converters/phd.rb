require 'rexml/document'

class Sunniesnow::Convert::PHDiver < Sunniesnow::Convert::Converter

	EPS = 1e-8
	DT = 1.0 / 30
	X_SCALE = 100*Math.sqrt(2)
	Y_SCALE = 100

	class Polynomial
		attr_reader :coef

		def initialize coef
			@coef = coef
		end

		def call x
			@coef.reverse_each.reduce(0) { _1 * x + _2 }
		end

		def linear?
			degree <= 1
		end

		def degree
			@coef.rindex { _1.abs > EPS } || 0
		end

		def derivative
			Polynomial.new (1...@coef.length).map { @coef[_1] * _1 }
		end

		# cubic Hermite spline interpolation
		def self.hermite p0, m0, p1, m1
			Polynomial.new [p0, m0, -3*p0 - 2*m0 + 3*p1 - m1, 2*p0 + m0 - 2*p1 + m1]
		end

		def self.bezier values
			values = values.dup
			n = values.length - 1
			binom = 1r
			Array.new n+1 do |k|
				r = binom * values.first
				(n-k).times { |i| values[i] = values[i+1] - values[i] }
				binom *= (n-k) / (k+1r)
				r
			end.then { Polynomial.new _1 }
		end
	end

	class Chart
		class VelocityControl
			class MoveChange
				attr_reader :time, :value, :duration

				def initialize element
					@time = element.attributes['time'].to_f
					@value = element.attributes['value'].to_f
					@duration = element.attributes['duration']&.to_f || 0.0
				end

				def to_sunniesnow_events old_value
					return [Sunniesnow::Chart::Event.new(@time, :globalSpeed, speed: @value)] if @duration.zero?
					n = (@duration / DT).ceil
					Array.new(n+1) { |i| Sunniesnow::Chart::Event.new @time+@duration*i/n, :globalSpeed, speed: old_value+(value-old_value)*i/n }
				end
			end

			attr_reader :initial_speed, :move_changes

			def initialize element
				@initial_speed = element.attributes['initial_speed'].to_f
				@move_changes = element.elements.to_enum(:each, 'MoveChange').map { MoveChange.new _1 }
			end

			def to_sunniesnow_events
				result = []
				result.push Sunniesnow::Chart::Event.new -100.0, :globalSpeed, speed: @initial_speed if @initial_speed != 1.0
				@move_changes.reduce @initial_speed do |old_value, change|
					result.concat change.to_sunniesnow_events old_value
					change.value
				end
				i = 1
				while i < result.length - 1
					if i >= 1 && result[i].time < result[i-1].time
						result.delete_at i-1
						i -= 1
					else
						i += 1
					end
				end
				result
			end
		end

		class RotationControl
			class Change
				attr_reader :time, :target_d_value, :set_d_value, :target_value, :set_value, :duration
				def initialize element
					@time = element.attributes['time'].to_f
					@target_d_value = element.attributes['targetDValue']&.to_f
					@target_value = element.attributes['targetValue']&.to_f
					@set_d_value = element.attributes['setDValue']&.to_f
					@set_value = element.attributes['setValue']&.to_f
					@duration = element.attributes['duration']&.to_f || 0.0
				end

				def targets last_value, last_d_value
					start_value = @set_value || last_value
					start_d_value = @set_d_value || last_d_value
					target_d_value = @target_d_value
					target_value = @target_value
					if target_d_value.nil? && target_value && @duration > 0
						target_d_value = (target_value - start_value) / @duration
					end
					if target_value.nil?
						target_d_value ||= start_d_value
						target_value = start_value + (start_d_value + target_d_value) / 2 * @duration
					end
					target_d_value ||= start_d_value
					[start_value, start_d_value, target_value, target_d_value]
				end
			end

			attr_reader :initial_angle, :initial_speed, :changes

			def initialize element
				@initial_angle = element.attributes['initial_angle'].to_f
				@initial_speed = element.attributes['initial_speed'].to_f
				@changes = element.elements.to_enum(:each, 'Change').map { Change.new _1 }
				@changes.sort_by! &:time
			end

			def to_sunniesnow_time_dependent_data_points
				result = [{ time: -100.0, value: @initial_angle - @initial_speed * 100 }]
				@changes.each_with_index do |change, index|
					state = start_state index
					before = state[0]
					start_value, start_d_value, target_value, target_d_value = change.targets *state
					if result.last[:time] != change.time || result.last[:value] != before
						result.push time: change.time, value: before
					end
					result.push time: change.time, value: start_value if start_value != before
					next_time = @changes[index + 1]&.time
					segment_end = change.time + change.duration
					segment_end = [segment_end, next_time].min if next_time
					if segment_end > change.time
						result.concat segment_data_points change, start_value, start_d_value, target_value, target_d_value, segment_end
					end
				end
				unless @changes.empty?
					final_time = @changes.last.time + @changes.last.duration
					result.push time: final_time + 100, value: angle_at(final_time + 100)
				end
				result
			end

			def segment_data_points change, start_value, start_d_value, target_value, target_d_value, end_time
				duration = change.duration
				return [] if duration <= 0
				polynomial = Polynomial.hermite start_value, start_d_value * duration, target_value, target_d_value * duration
				s_end = (end_time - change.time) / duration
				if polynomial.linear?
					[{ time: end_time, value: polynomial.(s_end) }]
				else
					n = [((end_time - change.time) / DT).ceil, 1].max
					(1..n).map do |i|
						s = s_end * i / n
						{ time: change.time + duration * s, value: polynomial.(s) }
					end
				end
			end

			def to_sunniesnow_events
				data_points = to_sunniesnow_time_dependent_data_points
				return [] if data_points.empty?
				first_time = data_points.first[:time]
				last_time = data_points.last[:time]
				result = Sunniesnow::Chart::Event.new first_time, :effectMultiple, from: :bgNotes, to: :tipPoints, duration: last_time - first_time
				result.time_dependent[:rotation] = { dataPoints: data_points }
				[result]
			end

			def start_state index
				@start_states ||= []
				return @start_states[index] if @start_states[index]
				change = @changes[index]
				if index.zero?
					return @start_states[index] = [@initial_angle + @initial_speed * change.time, @initial_speed]
				end
				prev = @changes[index - 1]
				start_value, start_d_value, target_value, target_d_value = prev.targets *start_state(index - 1)
				if prev.duration > 0 && change.time < prev.time + prev.duration
					s = (change.time - prev.time) / prev.duration
					polynomial = Polynomial.hermite start_value, start_d_value * prev.duration, target_value, target_d_value * prev.duration
					@start_states[index] = [polynomial.(s), polynomial.derivative.(s) / prev.duration]
				else
					delta = change.time - prev.time - prev.duration
					@start_states[index] = [target_value + target_d_value * delta, target_d_value]
				end
			end

			def angle_at time
				return @initial_angle + @initial_speed * time if @changes.empty?
				index = (@changes.bsearch_index { _1.time > time } || @changes.length) - 1
				return @initial_angle + @initial_speed * time if index < 0
				change = @changes[index]
				start_value, start_d_value, target_value, target_d_value = change.targets *start_state(index)
				return start_value if time < change.time
				return target_value + target_d_value * (time - change.time - change.duration) if change.duration.zero? || time >= change.time + change.duration
				Polynomial.hermite(start_value, start_d_value * change.duration, target_value, target_d_value * change.duration).((time - change.time) / change.duration)
			end

			def fix_judgement_position event
				return unless %i[tap hold flick drag dragFlick].include? event.type
				x = event[:x]
				y = event[:y]
				angle = angle_at event.time # note that this angle is clockwise, while flick angles are counterclockwise
				cos = Math.cos angle
				sin = Math.sin angle
				event[:x] = x * cos + y * sin
				event[:y] = -x * sin + y * cos
				(event.time_dependent[:x] ||= {})[:value] = x
				(event.time_dependent[:y] ||= {})[:value] = y
				if %i[flick dragFlick].include? event.type
					event[:angle] -= angle
					(event.time_dependent[:rotation] ||= {})[:value] = angle
				end
			end
		end

		class ShearControl
			class ShearChange
				attr_reader :time, :x, :y, :easy, :duration
				def initialize element
					@time = element.attributes['time'].to_f
					@x = element.attributes['x'].to_f
					@y = element.attributes['y'].to_f
					@easy = element.attributes['easy']&.to_sym
					@duration = element.attributes['duration']&.to_f || 0.0
				end
			end
			attr_reader :shear_changes
			def initialize element
				unless element
					@shear_changes = []
					return
				end
				@shear_changes = element.elements.to_enum(:each, 'ShearChange').map { ShearChange.new _1 }
			end
		end

		class TrackWidth
			class Change
				attr_reader :time, :beat_modify, :beat_modify_power, :value, :easy, :duration
				def initialize element
					@time = element.attributes['time'].to_f
					@beat_modify = element.attributes['beatModify']&.to_f
					@beat_modify_power = element.attributes['beatModifyPower']&.to_f
					@value = element.attributes['value']&.to_f
					@easy = element.attributes['easy']&.to_sym
					@duration = element.attributes['duration']&.to_f || 0.0
				end
			end
			attr_reader :changes
			def initialize element
				unless element
					@changes = []
					return
				end
				@changes = element.elements.to_enum(:each, 'Change').map { Change.new _1 }
				@changes.sort_by! &:time
			end
		end

		class TrackColor
			class Change
				attr_reader :time, :left_layer_alpha, :right_layer_alpha, :center_layer_alpha, :left, :right, :center, :duration
				attr_reader :left_beat_modify, :left_beat_modify_power, :right_beat_modify, :right_beat_modify_power, :center_beat_modify, :center_beat_modify_power
				attr_reader :left_bar_modify, :left_bar_modify_power, :right_bar_modify, :right_bar_modify_power, :center_bar_modify, :center_bar_modify_power
				def initialize element
					@time = element.attributes['time'].to_f
					@left_layer_alpha = element.attributes['leftLayerAlpha']&.to_f
					@right_layer_alpha = element.attributes['rightLayerAlpha']&.to_f
					@center_layer_alpha = element.attributes['centerLayerAlpha']&.to_f
					@left = element.attributes['left']
					@right = element.attributes['right']
					@center = element.attributes['center']
					@left_beat_modify = element.attributes['leftBeatModify']&.to_f
					@left_beat_modify_power = element.attributes['leftBeatModifyPower']&.to_f
					@right_beat_modify = element.attributes['rightBeatModify']&.to_f
					@right_beat_modify_power = element.attributes['rightBeatModifyPower']&.to_f
					@center_beat_modify = element.attributes['centerBeatModify']&.to_f
					@center_beat_modify_power = element.attributes['centerBeatModifyPower']&.to_f
					@left_bar_modify = element.attributes['leftBarModify']&.to_f
					@left_bar_modify_power = element.attributes['leftBarModifyPower']&.to_f
					@right_bar_modify = element.attributes['rightBarModify']&.to_f
					@right_bar_modify_power = element.attributes['rightBarModifyPower']&.to_f
					@center_bar_modify = element.attributes['centerBarModify']&.to_f
					@center_bar_modify_power = element.attributes['centerBarModifyPower']&.to_f
					@duration = element.attributes['duration']&.to_f || 0.0
				end
			end

			attr_reader :left, :right, :changes
			def initialize element
				unless element
					@changes = []
					return
				end
				@left = element.attributes['left']
				@right = element.attributes['right']
				@changes = element.elements.to_enum(:each, 'Change').map { Change.new _1 }
				@changes.sort_by! &:time
			end
		end

		class Line
			class Point
				class Control
					attr_reader :type, :x, :y

					def initialize element
						@type = element.attributes['type'].to_sym
						@x = element.attributes['x'].to_f * X_SCALE
						@y = element.attributes['y'].to_f * -Y_SCALE
					end
				end

				Vector2 = Struct.new :x, :y

				attr_reader :time, :x, :y, :controls

				def initialize element
					@time = element.attributes['time'].to_f
					@x = element.attributes['x'].to_f * X_SCALE - X_SCALE / 2
					@y = element.attributes['y'].to_f * -Y_SCALE + Y_SCALE / 2
					@controls = element.elements.to_enum(:each, 'Control').map { Control.new _1 }
				end

				def control_points type
					@controls.filter_map { _1 if _1.type == type }.map { Vector2.new @x + _1.x, @y + _1.y }
				end
			end

			class Note
				ANGLES = {
					Left: Math::PI,
					Right: 0,
					Up: Math::PI/2,
					Down: -Math::PI/2,
				}

				attr_reader :type, :time, :direction, :weight, :finish, :finish_direction, :finish_weight

				def initialize element
					@type = element.attributes['type'].to_sym
					@time = element.attributes['time'].to_f
					@direction = element.attributes['direction']&.to_sym
					@weight = element.attributes['weight']&.to_f
					@finish = element.attributes['finish']&.to_f
					@finish_direction = element.attributes['finishDirection']&.to_sym
					@finish_weight = element.attributes['finishWeight']&.to_f
				end

				def to_sunniesnow_events line
					x, y = line.coords_at @time
					case @type
					when :single
						[Sunniesnow::Chart::Event.new(@time, :tap, x:, y:)]
					when :drag
						[Sunniesnow::Chart::Event.new(@time, :flick, x:, y:, angle: ANGLES[@direction])]
					when :check
						[Sunniesnow::Chart::Event.new(@time, :drag, x:, y:)]
					when :long
						event = Sunniesnow::Chart::Event.new @time, :hold, x:, y:, duration: @finish - @time
						x1, y1 = line.coords_at @finish
						event.time_dependent[:x] = { dataPoints: [{ time: @finish, value: x1 }] }
						event.time_dependent[:y] = { dataPoints: [{ time: @finish, value: y1 }] }
						if @finish_direction
							[event, Sunniesnow::Chart::Event.new(@finish, :dragFlick, x: x1, y: y1, angle: ANGLES[@finish_direction])]
						else
							[event]
						end
					end
				end
			end

			attr_reader :shape, :notes, :id

			def initialize element, id
				@shape = element.elements.to_enum(:each, 'Shape/Point').map { Point.new _1 }
				@shape.sort_by! &:time
				@reversed_shape = @shape.reverse
				@notes = element.elements.to_enum(:each, 'Notes/Note').map { Note.new _1 }
				@id = id
			end

			def coords_at time
				i = @shape.length - (@reversed_shape.bsearch_index { _1.time <= time } || @shape.length)
				point1, point2 = @shape[i-1], @shape[i]
				return [point1.x, point1.y] unless point2
				return [point2.x, point2.y] if i.zero? || point1.time == point2.time
				points = [point1, *point1.control_points(:next), *point2.control_points(:prev), point2]
				s = (time - point1.time) / (point2.time - point1.time)
				[Polynomial.bezier(points.map &:x).(s), Polynomial.bezier(points.map &:y).(s)]
			end

			def placeholders_between point1, point2
				points = [point1, *point1.control_points(:next), *point2.control_points(:prev), point2]
				xs = Polynomial.bezier points.map &:x
				ys = Polynomial.bezier points.map &:y
				return [Sunniesnow::Chart::Event.new(point1.time, :placeholder, x: point1.x, y: point1.y, tipPoint: @id)] if xs.linear? && ys.linear?
				n = [(point2.time - point1.time) / DT, 1].max.ceil
				n.times.map do |i|
					s = i.to_f / n
					Sunniesnow::Chart::Event.new point1.time + (point2.time - point1.time) * s, :placeholder, x: xs.(s), y: ys.(s), tipPoint: @id
				end
			end

			def to_sunniesnow_events
				return [] if @shape.empty?
				result = []
				@shape.each_cons(2) { result.concat placeholders_between _1, _2 }
				result.push Sunniesnow::Chart::Event.new @shape.last.time, :placeholder, x: @shape.last.x, y: @shape.last.y, tipPoint: @id
				shape_reverse = result.reverse
				notes = @notes.each_with_object([]) { _2.concat _1.to_sunniesnow_events self }
				notes.each do |event|
					next unless event.type == :hold
					i = result.bsearch_index { _1.time > event.time }
					j = result.length - shape_reverse.bsearch_index { _1.time < event.time + event[:duration] }
					result[i...j].each do |placeholder|
						event.time_dependent[:x][:dataPoints].push time: placeholder.time, value: placeholder[:x]
						event.time_dependent[:y][:dataPoints].push time: placeholder.time, value: placeholder[:y]
					end
				end
				result.concat notes
			end
		end

		attr_reader :velocity_control, :rotation_control, :shear_control, :track_width, :track_color, :lines

		def initialize xml
			@doc = REXML::Document.new xml
			@velocity_control = VelocityControl.new @doc.elements['Score/VelocityControl']
			@rotation_control = RotationControl.new @doc.elements['Score/RotationControl']
			@shear_control = ShearControl.new @doc.elements['Score/ShearControl']
			@track_width = TrackWidth.new @doc.elements['Score/TrackWidth']
			@track_color = TrackColor.new @doc.elements['Score/TrackColor']
			@lines = @doc.elements.to_enum(:each, 'Score/Lines/Line').with_index.map { Line.new _1, _2 }
		end

		def to_sunniesnow_events
			result = []
			result.concat @velocity_control.to_sunniesnow_events
			result.concat @rotation_control.to_sunniesnow_events
			@lines.each { result.concat _1.to_sunniesnow_events }
			result.each { @rotation_control.fix_judgement_position _1 }
			result
		end

		def name
			@doc.root.attributes['name']
		end
	end

	COLORS = {
		tutorial: '#0a00d0',
		easy: '#61a500',
		normal: '#008ad2',
		hard: '#cc0000',
		extra: '#9c27d9',
	}.freeze

	def convert_to_chart input, offset: 0.0, title: '', artist: '', charter: 'LINE Games & sunniesnow-convert', difficulty_name: nil, difficulty: 0
		chart = Chart.new input
		result = ::Sunniesnow::Chart.new
		result.title = title
		result.artist = artist
		result.difficulty_name = difficulty_name || chart.name
		result.difficulty = difficulty.to_s
		result.difficulty_color = COLORS[result.difficulty_name[/\w+/].downcase.to_sym] || '#7f7f7f' 
		result.events.replace chart.to_sunniesnow_events
		result.events.each do |event|
			event.time -= offset
			event.time_dependent.each_value do |data|
				data[:dataPoints]&.each { _1[:time] -= offset }
			end
		end
		result
	end
end