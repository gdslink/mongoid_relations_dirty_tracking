require 'mongoid'
require 'active_support/concern'
require 'active_support/core_ext/module/aliasing'


module Mongoid
  module RelationsDirtyTracking
    extend ActiveSupport::Concern

    included do
      after_initialize  :store_relations_shadow
      after_save        :store_relations_shadow

      cattr_accessor :relations_dirty_tracking_options
      self.relations_dirty_tracking_options = { only: [], except: ['versions'] }

    end


    def store_relations_shadow
      @relations_shadow = {}
      self.class.tracked_relations.each do |rel_name|
        @relations_shadow[rel_name] = tracked_relation_attributes(rel_name)
      end
    end

    def relation_changes
      changes = {}
      @relations_shadow.each_pair do |rel_name, shadow_values|

        current_values = tracked_relation_attributes(rel_name)

        if( shadow_values.is_a?(Array) && current_values.is_a?(Array) && shadow_values.count > current_values.count) then
            $i = current_values.count
            while $i < shadow_values.count  do
                current_values << nil
               $i +=1
            end
        end

        new_changes = transform_changes_by_type(current_values)
        changes[rel_name] = new_changes if new_changes and new_changes[0] != new_changes[1]
      end
      changes
    end

    def transform_changes_by_type(o)
      case o
      when Hash
        transform_hash(o)
      when Array
        transform_array(o)
      else
        o
      end
    end

    def transform_hash(h)
      o = h.inject({}) do |hash, element|
        hash[element[0]] = element[1].is_a?(Array) ? element[1][0] : element[1]
        hash
      end
      m = h.inject({}) do |hash, element|
        hash[element[0]] = element[1].is_a?(Array) ? element[1][1] : element[1]
        hash
      end
      return [o, m]
    end

    def transform_array(a)

      o, m = [], []
      a.each do |h|
        if(h != nil) then
          r = transform_hash(h)
          o << r[0]
          m << r[1]
        else
          o << {}
          m << nil
        end
      end
      return [o, m]
    end

    def changes_with_relations
      (changes || {}).merge relation_changes
    end

    def relations_changed?
      !relation_changes.empty?
    end


    def changed_with_relations?
      changes or relations_changed?
    end

    def restore_changes
      @restore_changes = (changes || {}).merge previous_changes unless previous_changes.empty?
    end

    def tracked_relation_attributes(rel_name)
      rel_name = rel_name.to_s
      values = nil
      if meta = relations[rel_name]
        values = if meta.relation == Mongoid::Association::Embedded::EmbedsOne
                   method_to_call = send(rel_name).respond_to?(:changes_with_relations) ? :changes_with_relations : :changes
                   send(rel_name) && send(rel_name).send(method_to_call).try(:clone)#.delete_if {|key, _| ['edited_by', 'locked'].include? key } #1.7.1
                 elsif meta.relation == Mongoid::Association::Embedded::EmbedsMany
                   send(rel_name) && send(rel_name).map {|child|
                     method_to_call = child.respond_to?(:changes_with_relations) ? :changes_with_relations : :changes
                     child.send(method_to_call)
                   }#.delete_if {|key, _| ['edited_by', 'locked'].include? key } #1.7.1
                 elsif meta.relation == Mongoid::Association::Referenced::HasOne
                   send(rel_name) && { "#{meta.key}" => send(rel_name)[meta.key] }
                 elsif meta.relation == Mongoid::Association::Referenced::HasMany
                   send("#{rel_name.singularize}_ids").map {|id| { "#{meta.key}" => id } } rescue nil
                 elsif meta.relation == Mongoid::Association::Referenced::HasAndBelongsToMany
                   send("#{rel_name.singularize}_ids").map {|id| { "#{meta.primary_key}" => id } } rescue nil
                 elsif meta.relation == Mongoid::Association::Referenced::BelongsTo
                   send(meta.foreign_key) && { "#{meta.foreign_key}" => send(meta.foreign_key)}
                 end
      end
      values
    end

    def changes
      return super if @restore_changes.nil?
      @restore_changes
    end

    def remove_change(name)
      changes.delete(name.to_s)
    end

    module ClassMethods

      def relations_dirty_tracking(options = {})
        relations_dirty_tracking_options[:only] += [options[:only] || []].flatten.map(&:to_s)
        relations_dirty_tracking_options[:except] += [options[:except] || []].flatten.map(&:to_s)
      end


      def track_relation?(rel_name)
        rel_name = rel_name.to_s
        options = relations_dirty_tracking_options
        to_track = (!options[:only].blank? && options[:only].include?(rel_name)) \
          || (options[:only].blank? && !options[:except].include?(rel_name))

        to_track && [Mongoid::Association::Embedded::EmbedsOne, Mongoid::Association::Embedded::EmbedsMany,
                     Mongoid::Association::Referenced::HasOne, Mongoid::Association::Referenced::HasMany,
                     Mongoid::Association::Referenced::HasAndBelongsToMany, Mongoid::Association::Referenced::BelongsTo].include?(relations[rel_name].try(:relation))
      end


      def tracked_relations(pForceUpdate=false)
        if(pForceUpdate == true) then
          @tracked_relations = nil
        end 
        @tracked_relations ||= relations.keys.select {|rel_name| track_relation?(rel_name) }
      end
    end
  end
end
