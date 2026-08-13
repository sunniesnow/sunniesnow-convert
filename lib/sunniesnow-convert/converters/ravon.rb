class Sunniesnow::Convert::Ravon < Sunniesnow::Convert::Converter

	DIFFICULTY_COLORS = {
		enjoy: '#004ef6',
		handzup: '#3df600',
		core: '#f60000',
		overnight: '#c400f6',
	}
	DIFFICULTY_COLORS.default = '#7f7f7f'

	class Chart

		class Note
			attr_accessor :beat, :x, :y, :direction, :duration_beats, :has_overlap

			def initialize beat, x, y, direction, duration_beats = 0r
				@beat = beat
				@x = x
				@y = y
				@direction = direction
				@duration_beats = duration_beats
				@has_overlap = false
			end
		end

		class GuideLine
			attr_accessor :beat, :x, :y, :direction, :fading_in_beats, :fading_out_beats, :duration_beats

			def initialize beat, x, y, direction, fading_in_beats = 0r
				@beat = beat
				@x = x
				@y = y
				@direction = direction
				@fading_in_beats = fading_in_beats
				@fading_out_beats = 0r
				@duration_beats = 0r
			end
		end

		# 400 is the default hi-speed in player settings in RAVON
		def initialize input, user_speed: 400
			@user_speed = user_speed
			input.each_line(chomp: true) do |line|
				parse line
			rescue => e
				puts line
				raise e
			end
		end

		def time_at beat
			item = @bpm_changes.bsearch { _1[:beat] <= beat }
			item[:time] + (beat - item[:beat]) / item[:bps]
		end

		# same as time_at, but assumes the beat is after the most recent bpm change
		def recent_time_at beat
			time, beat0, bps = @bpm_changes.first.values_at :time, :beat, :bps
			time + (beat - beat0) / bps
		end

		def coords_at_tile x, y
			[@grid_origin_x + x * @grid_side_length, @grid_origin_y + y * @grid_side_length]
		end

		def parse line
			case line
			when /^\s*$/, %r{^(/|-)}
				# ignore empty line or comments
			when /^([A-Z]+):(.*)$/
				__send__ "metadata_#{$1.downcase}", $2
			when /^#([A-Z]+)\s*(.*?)?$/
				__send__ "control_#{$1.downcase}", $2
			when /^@/
				@beat += @beats_per_measure
			when /^([a-z])(;(.*?);?)?$/
				__send__ "events_#{$1}", *$3&.split(?;)
			end
		end

		def metadata_version input
			raise 'Unsupported format' unless input == '3' || input == '2'
		end

		def metadata_size input
			@col_count, @row_count = input.split(?,).map &:to_i
			@grid_side_length = [200r / (@col_count - 1), 100r / (@row_count - 1)].min
			@grid_origin_x = -@grid_side_length * (@col_count - 1) / 2
			@grid_origin_y = -@grid_side_length * (@row_count - 1) / 2
			# Origin of the factor 13/7200:
			# The formula for the scroll speed is:
			#   speed (px/beat) = multiplier * SPAWN_DISTANCE / spawnBeatRange,
			#   SPAWN_DISTANCE = 1300,
			#   spawnBeatRange = DEFAULT_SPAWN_NOTE_RANGE * targetBPM / hiSpeed,
			#   DEFAULT_SPAWN_NOTE_RANGE = 8,
			# where
			# - `hiSpeed` is the player setting of hi-speed,
			# - `multiplier` is determined by the speed event parameter (`m` and `c` values; see #events_h),
			#   which equals `m` for `m` event and `c / hiSpeed` for `c` event.
			# To relate pixels to the grid side length, know that the total grid width is
			#   GRID_WIDTH = 1500.
			# Thus, the base speed factor, defined as
			# the fraction of the total grid width travelled per second when c = 1 and curBPM = targetBPM,
			# is calculated as follows:
			#   SPAWN_DISTANCE / (60 * DEFAULT_SPAWN_NOTE_RANGE * GRID_WIDTH) = 13/7200.
			@base_speed = @row_count * @grid_side_length * 13/7200
		end

		def metadata_format input
			raise 'Unsupported format' unless input == '1'
		end

		def metadata_offset input
			@offset = input.to_f
		end

		def metadata_bpm input
			@bpm_changes = [{beat: 0, time: 0, bps: input.to_f / 60}]
			@target_bps ||= @bpm_changes.first[:bps]
		end

		def metadata_targetbpm input
			@target_bps = input.to_f / 60
		end

		def control_start input
			@beats_per_measure = 4r
			@notes = []
			@guide_lines = []
			@guide_start = Array.new(@col_count) { Array.new(@row_count) { Array.new 4 } }
			@beat = 0
			@speed_changes = []
			speed_event nil, @user_speed
		end

		def control_bpm input
			@bpm_changes.unshift({beat: @beat, time: recent_time_at(@beat), bps: input.to_f / 60})
			speed_event @beat
		end

		def control_measure input
			@beats_per_measure = input.split(?/).map(&:to_i).reduce(:quo) * 4
		end

		def control_end input
			@notes.sort_by! { [_1.beat, _1.x, _1.y] }
			@notes.each_cons 2 do |note1, note2|
				note2.has_overlap = note1.beat == note2.beat && note1.x == note2.x && note1.y == note2.y
			end
		end

		def events_n *args
			note_events *args
		end

		def events_j *args
			note_events *args
		end

		def events_p *args
			# do nothing
		end

		def events_h pattern, *factors
			pattern = pattern.gsub ?\s, ''
			unit = @beats_per_measure / pattern.length
			factors.map! { _1.to_f }
			pattern.each_char.with_index do |c, i|
				beat = @beat + i * unit
				case c
				when ?0, ?1
					# do nothing; c == ?1 seems to be non-standard, but it appears once in abyss/data4
				when ?m
					speed_event beat, factors.shift * @user_speed
				when ?c
					speed_event beat, factors.shift
				else
					raise "Unknown event type: #{c}"
				end
			end
		end

		def note_events x, y, direction, pattern, *durations
			x = x.to_i
			y = y.to_i
			direction = direction.to_i
			pattern = pattern.gsub ?\s, ''
			unit = @beats_per_measure / pattern.length
			durations.map! { _1.to_i * unit }
			pattern.each_char.with_index do |c, i|
				beat = @beat + i * unit
				case c
				when ?.
				when ?1
					@notes.push Note.new beat, x, y, direction
				when ?h
					@notes.push Note.new beat, x, y, direction, durations.shift
				when ?s
					@guide_lines.push(@guide_start[x][y][direction] = GuideLine.new(beat, x, y, direction, durations.shift))
				when ?f
					@guide_start[x][y][direction]&.duration_beats = beat - @guide_start[x][y][direction].beat
					@guide_start[x][y][direction]&.fading_out_beats = durations.shift
					@guide_start[x][y][direction] = nil
				when ?q
					@guide_lines.push(@guide_start[x][y][direction] = GuideLine.new(beat, x, y, direction))
				when ?e
					@guide_start[x][y][direction]&.duration_beats = beat - @guide_start[x][y][direction].beat
					@guide_start[x][y][direction] = nil
				else
					raise "Unknown event type: #{c}"
				end
			end
		end

		def speed_event beat, factor = nil
			time = beat ? recent_time_at(beat) : -Float::INFINITY
			factor ||= @speed_changes.first[:factor]
			@speed_changes.unshift({time:, factor:, speed: @bpm_changes.first[:bps] * factor / @target_bps})
		end

		def note_to_sunniesnow_events note
			@tip_point_id = @tip_point_id ? @tip_point_id + 1 : 0
			event = ::Sunniesnow::Chart::Event.new time_at(note.beat), note.has_overlap ? :placeholder : note.duration_beats.zero? ? :tap : :hold
			event[:x], event[:y] = coords_at_tile note.x, note.y
			event[:duration] = time_at(note.beat + note.duration_beats) - event.time if event.type == :hold
			event[:tipPoint] = @tip_point_id
			result = [event]
			coord, other_coord = note.direction.even? ? [:x, :y] : [:y, :x]
			event[coord] *= -1 if note.direction < 2
			bound = event[coord] + @grid_side_length * (@col_count * 13/15r - 1/2r)
			result = (@speed_changes.bsearch_index { _1[:time] <= event.time }..).each_with_object [event] do |i, events|
				e = events.last
				new_time, speed = @speed_changes[i].values_at :time, :speed
				speed *= @base_speed
				new_z = e[coord] + (e.time - new_time) * speed
				if new_z >= bound
					new_z = bound
					new_time = e.time - (new_z - e[coord]) / speed
					spawn_found = true
				end
				placeholder = ::Sunniesnow::Chart::Event.new new_time, :placeholder
				placeholder[coord] = new_z
				placeholder[other_coord] = e[other_coord]
				placeholder[:tipPoint] = @tip_point_id
				events.push placeholder
				break events if spawn_found
			end
			result.each { _1[coord] *= -1 } if note.direction < 2
			result
		end

		def guide_line_to_sunniesnow_event guide_line
			result = ::Sunniesnow::Chart::Event.new time_at(guide_line.beat), :bgNote
			result[:x], result[:y] = coords_at_tile guide_line.x, guide_line.y
			result[:duration] = time_at(guide_line.beat + guide_line.duration_beats) - result.time
			result
		end

		def to_sunniesnow_events
			result = @notes.flat_map { note_to_sunniesnow_events _1 }
			result.concat @guide_lines.map { guide_line_to_sunniesnow_event _1 }
			result.each do |event|
				event[:x] = event[:x].to_f
				event[:y] = event[:y].to_f
				event.time += @offset
			end
		end
	end

	def convert_to_chart input, user_speed: 550, title: '', artist: '', charter: 'Synthnova & sunniesnow-convert', difficulty_name: 'UNKNOWN', difficulty: '0='
		chart = Chart.new input, user_speed: user_speed
		result = ::Sunniesnow::Chart.new
		result.title = title
		result.artist = artist
		result.charter = charter
		result.difficulty_name = difficulty_name
		result.difficulty = if difficulty.end_with? '='
			difficulty[0..-2]
		elsif difficulty.end_with? '+'
			result.difficulty_sup = '+'
			difficulty[0..-2]
		else
			difficulty
		end
		result.difficulty_color = DIFFICULTY_COLORS[difficulty_name.downcase.to_sym]
		result.events.replace chart.to_sunniesnow_events
		result
	end
end
